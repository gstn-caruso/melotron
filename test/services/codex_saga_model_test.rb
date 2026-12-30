require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/bridge_server")
require Rails.root.join("lib/melotron_codex_saga/app_server")
require "tmpdir"

class CodexSagaModelTest < ActiveSupport::TestCase
  include MelotronCodexSaga

  class FakeChannel
    attr_reader :requests, :closed

    def initialize(result: CodexSagaModelTest.result, credits: false, isolated: true, failure: false, callback: false, tool: false, stall: false, environments: [], omit_rate_limit_reached: false, windows: { "primary" => { "usedPercent" => 10 }, "secondary" => { "usedPercent" => 25 } }, model: MelotronCodexSaga::AppServer::MODEL)
      @requests = []
      @messages = []
      @result = result
      @credits = credits
      @isolated = isolated
      @failure = failure
      @callback = callback
      @tool = tool
      @stall = stall
      @environments = environments
      @windows = windows
      @model = model
      @omit_rate_limit_reached = omit_rate_limit_reached
    end

    def send_message(message)
      @requests << message
      return unless message[:method]

      id = message[:id]
      result = case message[:method]
      when "initialize" then {}
      when "initialized" then return
      when "account/read" then { "account" => { "type" => "chatgpt" } }
      when "account/rateLimits/read"
        { "accountId" => "fictional-account", "ordinaryUsageAllowed" => true, "rateLimits" => {
          "spendControlReached" => false,
          "credits" => { "hasCredits" => @credits, "unlimited" => false, "balance" => "0" }
        }.merge(@windows).merge(@omit_rate_limit_reached ? {} : { "rateLimitReachedType" => nil }) }
      when "thread/start"
        { "isolatedDynamicTools" => @isolated, "thread" => { "ephemeral" => true, "id" => "fictional-thread" }, "environments" => @environments,
          "model" => @model, "modelProvider" => "openai", "approvalPolicy" => "never",
          "sandbox" => { "type" => "readOnly", "networkAccess" => false } }
      when "turn/start"
        @messages << { "id" => 991, "method" => "item/tool/requestApproval" } if @callback
        @messages << event("fictional-thread", "fictional-turn", "item/started", { "item" => { "type" => "commandExecution" } }) if @tool
        @messages << event("other-thread", "fictional-turn", "item/completed", { "item" => { "type" => "agentMessage", "text" => "other" } })
        @messages << event("fictional-thread", "other-turn", "item/completed", { "item" => { "type" => "agentMessage", "text" => "other turn" } })
        @messages << event("fictional-thread", "fictional-turn", "item/completed",
          { "item" => { "type" => "agentMessage", "phase" => "final_answer", "text" => @result.to_json } })
        { "turn" => { "id" => "fictional-turn" } }
      when "turn/interrupt" then {}
      else raise "Unexpected method"
      end
      @messages << { "id" => id, "result" => result }
      if message[:method] == "turn/start" && !@stall
        @messages << event("fictional-thread", "fictional-turn", "turn/completed",
          { "turn" => { "id" => "fictional-turn", "status" => @failure ? "failed" : "completed" } })
      end
    end

    def receive
      sleep 1 if @stall && @messages.empty?
      @messages.shift || raise(MelotronCodexSaga::Unavailable)
    end

    def close
      @closed = true
    end

    private

    def event(thread, turn, method, params)
      { "method" => method, "params" => { "threadId" => thread, "turnId" => turn }.merge(params) }
    end
  end

  class FakeProvider
    attr_reader :calls

    def initialize(&behavior)
      @calls = []
      @behavior = behavior || ->(_data) { CodexSagaModelTest.result }
    end

    def generate(data)
      @calls << data
      @behavior.call(data)
    end
  end

  test "local music bridge uses fixed Sol without tools or permissive research quota" do
    seed={"ref"=>"collection:1","title"=>"Seed","artist"=>"Band","year"=>1994}
    candidate={"ref"=>"collection:2","title"=>"Other","artist"=>"Another","year"=>1995,"facts"=>[{"type"=>"genre","value"=>"Metal"}]}
    contract=LocalMusicRelationsProtocol
    envelope=contract.request(seed:seed,candidates:[candidate])
    output={"selections"=>[{"ref"=>"collection:2","evidence"=>[0]}]}
    channel=FakeChannel.new(result:output,model:contract::MODEL)
    provider=AppServer.new(quota:quota,local_music_relations_enabled:true,local_music_relations_pilot:["collection:1"],channel_factory:->{channel})
    bridge=BridgeServer.new(path:"/unused",provider:provider)
    assert_equal({"result"=>output},bridge_request(bridge,envelope))
    start=channel.requests.find { |r| r[:method]=="thread/start" }.fetch(:params)
    assert_equal contract::MODEL,start[:model]
    assert_equal true,start[:isolatedDynamicTools]
    assert_empty start[:dynamicTools]
    assert_empty start[:environments]
    assert_equal false,start[:allowProviderModelFallback]
    assert_equal "low",channel.requests.find { |r| r[:method]=="turn/start" }.fetch(:params).fetch(:effort)
    bad=FakeChannel.new(model:contract::MODEL,windows:{"primary"=>{"usedPercent"=>1},"secondary"=>nil})
    provider=AppServer.new(quota:quota,local_music_relations_enabled:true,local_music_relations_pilot:["collection:1"],channel_factory:->{bad})
    assert_raises(UnverifiedQuotaWindow) { provider.generate_local_music_relations(contract.inventory(envelope)) }
    refute bad.requests.any? { |r| r[:method]=="thread/start" }
    disabled=AppServer.new(quota:quota,channel_factory:->{raise "not allowed"})
    assert_raises(Unavailable) { disabled.generate_local_music_relations(contract.inventory(envelope)) }
  end

  test "director relations require explicit pilot and strict quota before any low effort turn" do
    contract = DirectorRelationsProtocol
    director = { "provider" => "wikidata", "id" => "Q100" }
    candidate = { "id" => "tt2222222", "kind" => "movie", "title" => "Fixture other film", "year" => 1990,
      "directors" => [{ "provider" => "wikidata", "id" => "Q200" }],
      "facts" => [{ "type" => "tag", "value" => "Memory" }] }
    input = { "director" => director, "candidates" => [candidate] }
    envelope = contract.request(input)
    result = { "selections" => [{ "id" => "tt2222222", "evidence" => [0] }] }
    channel = FakeChannel.new(result: result, model: contract::MODEL)
    provider = AppServer.new(quota: quota, director_relations_enabled: true, director_relations_pilot: ["wikidata:Q100"],
      channel_factory: -> { channel })
    assert_equal({ "result" => result }, bridge_request(BridgeServer.new(path: "/unused", provider: provider), envelope))
    start = channel.requests.find { |r| r[:method] == "thread/start" }.fetch(:params)
    assert_equal contract::MODEL, start[:model]
    assert_empty start[:dynamicTools]
    assert_empty start[:environments]
    assert_equal false, start[:allowProviderModelFallback]
    assert_equal "low", channel.requests.find { |r| r[:method] == "turn/start" }.fetch(:params).fetch(:effort)
    bad = FakeChannel.new(model: contract::MODEL, windows: { "primary" => { "usedPercent" => 1 }, "secondary" => nil })
    provider = AppServer.new(quota: quota, director_relations_enabled: true, director_relations_pilot: ["wikidata:Q100"], channel_factory: -> { bad })
    failure = assert_raises(EntityResearchFailure) { provider.generate_director_relations(input) }
    refute failure.attempt.fetch("turn_started")
    refute failure.uncertain
    refute bad.requests.any? { |r| r[:method] == "thread/start" }
    disabled = AppServer.new(quota: quota, channel_factory: -> { raise "not allowed" })
    assert_raises(Unavailable) { disabled.generate_director_relations(input) }
    assert_raises(Unavailable) { contract.request(input.merge("candidates" => [candidate.merge("directors" => [director])])) }
  end

  def self.result
    { "summary" => "Una serie y una película.", "cover" => "collection:12",
      "works" => [{ "ref" => "collection:12", "role" => "series" }, { "ref" => "item:8", "role" => "movie" }] }
  end

  test "disabled by default and sends only a validated inventory without arbitrary prompt or seed" do
    transport = FakeProvider.new
    disabled = CodexSagaModel.new(path: "", transport: transport)
    assert_not disabled.enabled?
    assert_raises(Unavailable) { disabled.generate(prompt: prompt, schema: schema, seed: 1) }
    assert_empty transport.calls

    transport = Object.new
    received = []
    transport.define_singleton_method(:generate) { |request| received << request; CodexSagaModelTest.result }
    model = CodexSagaModel.new(path: "/fictional.sock", transport: transport)
    assert_equal self.class.result, model.generate(prompt: prompt, schema: schema, seed: 42)
    assert_equal "saga_editorial", received.sole.fetch("kind")
    assert_equal inventory, received.sole.fetch("inventory")
    assert_equal %w[inventory kind version], received.sole.keys.sort
    assert_raises(Unavailable) { model.generate(prompt: prompt, schema: {}, seed: 42) }
    malformed = inventory.merge("works" => [inventory.fetch("works").first.merge("role" => "extra")])
    assert_raises(Unavailable) { model.generate(prompt: prompt(malformed), schema: schema, seed: 42) }
    assert_equal 1, received.size
    refute_includes Protocol.prompt(inventory), "arbitrary instruction"
  end

  test "authorized bounded Unix transport round trip uses the host bridge without a real Codex call" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "saga.sock")
      provider = FakeProvider.new
      bridge = BridgeServer.new(path: path, provider: provider)
      server = Thread.new { bridge.run }
      begin
        Timeout.timeout(2) { sleep 0.01 until File.socket?(path) && (File.stat(path).mode & 0o777) == 0o600 }
        assert_equal 0o600, File.stat(path).mode & 0o777
        model = CodexSagaModel.new(path: path)
        assert_equal self.class.result, model.generate(prompt: prompt, schema: schema, seed: 9)
        assert_equal [inventory], provider.calls
      ensure
        server.kill
        server.join
      end
    end
  end

  test "bridge rejects additional fields and blocks subsequent calls after uncertain turn" do
    provider = FakeProvider.new { raise Uncertain }
    bridge = BridgeServer.new(path: "/unused", provider: provider)
    response = bridge_request(bridge, { "version" => 1, "kind" => "saga_editorial", "inventory" => inventory, "prompt" => "execute" })
    assert_equal({ "error" => "unavailable" }, response)
    assert_empty provider.calls
    request = { "version" => 1, "kind" => "saga_editorial", "inventory" => inventory }
    assert_equal({ "error" => "unavailable" }, bridge_request(bridge, request))
    assert_equal({ "error" => "unavailable" }, bridge_request(bridge, request))
    assert_equal 1, provider.calls.size
  end

  test "bridge accepts only fixed relationship provenance with compatible work roles" do
    provider = FakeProvider.new
    bridge = BridgeServer.new(path: "/unused", provider: provider)
    data = inventory.deep_dup
    data["works"][0]["evidence"] = "verified_wikidata_franchise"
    data["works"][1]["evidence"] = "declared_nfo_movie_set"
    request = { "version" => 1, "kind" => "saga_editorial", "inventory" => data }
    assert_equal({ "result" => self.class.result }, bridge_request(bridge, request))
    assert_equal [data], provider.calls
    [
      ["wikidata:Q17164884", 0], ["nfo:#{"a" * 64}", 1], ["declared_nfo_movie_set", 0], ["private local label", 1]
    ].each do |forged, index|
      invalid = request.deep_dup
      invalid["inventory"]["works"][index]["evidence"] = forged
      assert_equal({ "error" => "unavailable" }, bridge_request(bridge, invalid))
    end
    assert_equal 1, provider.calls.size
  end

  test "bridge client has a total timeout even for a peer that never returns JSON" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "saga.sock")
      server = UNIXServer.new(path)
      peer = Thread.new { client = server.accept; sleep 1; client.close }
      begin
        transport = BridgeClient.new(path: path, timeout: 0.05)
        assert_raises(Unavailable) { transport.generate(Protocol.request(prompt: prompt, schema: schema)) }
      ensure
        peer.kill
        peer.join
        server.close
      end
    end
  end

  test "app server verifies quota and isolation then accepts only final event from owned thread and turn" do
    channel = FakeChannel.new
    provider = AppServer.new(quota: quota, channel_factory: -> { channel })
    assert_equal self.class.result, provider.generate(inventory)
    start = channel.requests.find { |message| message[:method] == "thread/start" }.fetch(:params)
    assert_equal "never", start[:approvalPolicy]
    assert_equal "read-only", start[:sandbox]
    assert_equal true, start[:ephemeral]
    assert_equal true, start[:isolatedDynamicTools]
    assert_empty start[:dynamicTools]
    assert_empty start[:environments]
    assert_equal false, start[:allowProviderModelFallback]
    turn = channel.requests.find { |message| message[:method] == "turn/start" }.fetch(:params)
    assert_equal "default", turn[:serviceTier]
    assert_equal Protocol::SCHEMA, turn[:outputSchema]
    assert_empty turn[:environments]
    assert channel.closed
  end

  test "paid credits, unverified account, missing isolation or failed turn fail closed" do
    paid = FakeChannel.new(credits: true)
    assert_raises(Unavailable) { AppServer.new(quota: quota, channel_factory: -> { paid }).generate(inventory) }
    assert_not paid.requests.any? { |message| message[:method] == "thread/start" }
    unverified = FakeChannel.new
    assert_raises(Unavailable) do
      AppServer.new(quota: IncludedQuota.new(account: "fictional-account", verified: false), channel_factory: -> { unverified }).generate(inventory)
    end
    assert_not unverified.requests.any? { |message| message[:method] == "thread/start" }
    unsafe = FakeChannel.new(isolated: false)
    assert_raises(Unavailable) { AppServer.new(quota: quota, channel_factory: -> { unsafe }).generate(inventory) }
    assert_not unsafe.requests.any? { |message| message[:method] == "turn/start" }
    failed = FakeChannel.new(failure: true)
    assert_raises(Uncertain) { AppServer.new(quota: quota, channel_factory: -> { failed }).generate(inventory) }
    assert failed.closed
  end

  test "unverifiable or exhausted quota windows never start a thread or turn" do
    valid = { "usedPercent" => 79 }
    [
      { "primary" => valid },
      { "primary" => valid, "secondary" => nil },
      { "primary" => valid, "secondary" => {} },
      { "primary" => valid, "secondary" => { "usedPercent" => "0" } },
      { "primary" => valid, "secondary" => { "usedPercent" => 80 } },
      { "primary" => { "usedPercent" => 80 }, "secondary" => valid },
      { "primary" => nil, "secondary" => valid }
    ].each do |windows|
      channel = FakeChannel.new(windows: windows)
      assert_raises(UnverifiedQuotaWindow) { AppServer.new(quota: quota, channel_factory: -> { channel }).generate(inventory) }
      assert_not channel.requests.any? { |message| %w[thread/start turn/start].include?(message[:method]) }
      assert channel.closed
    end
    incomplete = FakeChannel.new(omit_rate_limit_reached: true)
    assert_raises(Unavailable) { AppServer.new(quota: quota, channel_factory: -> { incomplete }).generate(inventory) }
    assert_not incomplete.requests.any? { |message| %w[thread/start turn/start].include?(message[:method]) }
    assert incomplete.closed
    channel = FakeChannel.new(windows: { "primary" => valid, "secondary" => valid })
    assert_equal self.class.result, AppServer.new(quota: quota, channel_factory: -> { channel }).generate(inventory)
    assert_equal 1, channel.requests.count { |message| message[:method] == "turn/start" }
  end

  test "scoped explicit null quota policy never accepts missing malformed or exhausted windows or paid credits" do
    policy = IncludedQuota.new(account:"fictional-account", verified:true, allow_reported_null_secondary:true)
    valid = {"usedPercent"=>10}
    [ {"primary"=>valid}, {"primary"=>nil,"secondary"=>nil},
      {"primary"=>{"usedPercent"=>80},"secondary"=>nil}, {"primary"=>valid,"secondary"=>{}},
      {"primary"=>valid,"secondary"=>{"usedPercent"=>"10"}}, {"primary"=>valid,"secondary"=>{"usedPercent"=>80}} ].each do |windows|
      channel = FakeChannel.new(windows: windows)
      assert_raises(UnverifiedQuotaWindow) { policy.verify!(AppServerClient.new(channel)) }
      refute channel.requests.any? { |message| message[:method] == "thread/start" }
    end
    [nil, valid].each do |secondary|
      channel = FakeChannel.new(windows: {"primary"=>valid,"secondary"=>secondary})
      assert_nothing_raised { policy.verify!(AppServerClient.new(channel)) }
    end
    paid = FakeChannel.new(credits:true, windows: {"primary"=>valid,"secondary"=>nil})
    assert_raises(Unavailable) { policy.verify!(AppServerClient.new(paid)) }
    incomplete = FakeChannel.new(omit_rate_limit_reached:true, windows: {"primary"=>valid,"secondary"=>nil})
    assert_raises(Unavailable) { policy.verify!(AppServerClient.new(incomplete)) }
    wrong = IncludedQuota.new(account:"wrong-account", verified:true, allow_reported_null_secondary:true)
    assert_raises(Unavailable) { wrong.verify!(AppServerClient.new(FakeChannel.new(windows: {"primary"=>valid,"secondary"=>nil}))) }
  end

  test "unknown quota window emits a fixed diagnostic without disclosing any account values" do
    channel = FakeChannel.new(windows: { "primary" => { "usedPercent" => 1 }, "secondary" => nil })
    provider = AppServer.new(quota: quota, channel_factory: -> { channel })
    bridge = BridgeServer.new(path: "/unused", provider: provider)
    request = { "version" => 1, "kind" => "saga_editorial", "inventory" => inventory }
    _stdout, stderr = capture_io do
      assert_equal({ "error" => "unavailable" }, bridge_request(bridge, request))
    end
    assert_equal "Melotron Codex: no inference; both quota windows must be known and below 80%.\n", stderr
    assert_not channel.requests.any? { |message| %w[thread/start turn/start].include?(message[:method]) }
  end

  test "server callback is explicitly refused and turn is uncertain rather than retried" do
    channel = FakeChannel.new(callback: true)
    provider = AppServer.new(quota: quota, channel_factory: -> { channel })
    assert_raises(Uncertain) { provider.generate(inventory) }
    refusal = channel.requests.find { |message| message[:id] == 991 }
    assert_equal(-32601, refusal.dig(:error, :code))
    assert_equal 1, channel.requests.count { |message| message[:method] == "turn/start" }
  end

  test "unexpected tool item and timeout interrupt the known turn once; unknown turn is never interrupted" do
    [FakeChannel.new(tool: true), FakeChannel.new(stall: true)].each do |channel|
      provider = AppServer.new(quota: quota, channel_factory: -> { channel },
        client_factory: ->(connection) { AppServerClient.new(connection, turn_timeout: 0.03) })
      assert_raises(Uncertain) { provider.generate(inventory) }
      interrupts = channel.requests.select { |message| message[:method] == "turn/interrupt" }
      assert_equal [{ threadId: "fictional-thread", turnId: "fictional-turn" }], interrupts.map { |message| message[:params] }
      assert_equal 1, channel.requests.count { |message| message[:method] == "turn/start" }
    end
    channel = FakeChannel.new(callback: true)
    assert_raises(Uncertain) { AppServer.new(quota: quota, channel_factory: -> { channel }).generate(inventory) }
    assert_not channel.requests.any? { |message| message[:method] == "turn/interrupt" }
  end

  test "nonempty returned environments fail before starting inference" do
    channel = FakeChannel.new(environments: ["unexpected"])
    assert_raises(Unavailable) { AppServer.new(quota: quota, channel_factory: -> { channel }).generate(inventory) }
    assert_not channel.requests.any? { |message| message[:method] == "turn/start" }
  end

  test "busy bridge refuses a second generation while the first is in flight" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "saga.sock")
      started = Queue.new
      release = Queue.new
      provider = FakeProvider.new { started << true; release.pop; self.class.result }
      server = Thread.new { BridgeServer.new(path: path, provider: provider).run }
      first = nil
      begin
        Timeout.timeout(2) { sleep 0.01 until File.socket?(path) && (File.stat(path).mode & 0o777) == 0o600 }
        model = CodexSagaModel.new(path: path)
        first = Thread.new { model.generate(prompt: prompt, schema: schema, seed: 1) }
        Timeout.timeout(2) { started.pop }
        assert_raises(Unavailable) { model.generate(prompt: prompt, schema: schema, seed: 2) }
        release << true
        assert_equal self.class.result, first.value
        assert_equal 1, provider.calls.size
      ensure
        first&.kill if first&.alive?
        server.kill
        server.join
      end
    end
  end

  test "new context channel requires host scope before account and keeps Luna guard unchanged" do
    data_inventory = { "ref" => "collection:12", "title" => "Series fixture",
      "synopsis" => "A fictional family searches for a home on a remote island with new traditions." }
    request = ContextProtocol.request(reference: "collection:12", inventory: data_inventory)
    data = ContextProtocol.inventory(request)
    result = { "summary" => "Una familia busca un hogar en una isla remota." }
    channel = FakeChannel.new(result: result)
    quota = IncludedQuota.new(account: "fictional-account", verified: true)
    disabled = AppServer.new(quota: quota, context_pilot: ["collection:12"], channel_factory: -> { channel })
    bridge = BridgeServer.new(path: "/unused", provider: disabled)
    assert_equal({ "error" => "unavailable" }, bridge_request(bridge, request))
    assert_empty channel.requests
    provider = AppServer.new(quota: quota, context_enabled: true, context_pilot: ["collection:12"], channel_factory: -> { channel })
    bridge = BridgeServer.new(path: "/unused", provider: provider)
    assert_equal({ "error" => "unavailable" }, bridge_request(bridge, request.merge("reference" => "collection:99")))
    assert_equal({ "result" => result }, bridge_request(bridge, request))
    turn = channel.requests.find { |message| message[:method] == "turn/start" }.fetch(:params)
    assert_equal ContextProtocol::SERIES_SCHEMA, turn[:outputSchema]
    refute_includes turn[:input].to_json, "collection:12"
    assert_equal "gpt-6-luna", channel.requests.find { |message| message[:method] == "thread/start" }.dig(:params, :model)
    blocked = FakeChannel.new(result: result, windows: { "primary" => { "usedPercent" => 1 }, "secondary" => nil })
    provider = AppServer.new(quota: quota, context_enabled: true, context_pilot: ["collection:12"], channel_factory: -> { blocked })
    assert_raises(Unavailable) { provider.generate_context(data) }
    refute blocked.requests.any? { |message| message[:method] == "turn/start" }
  end

  test "context saga bounds longer overview and exact authorized series in one response" do
    context = inventory.merge("series_overview_inputs" => [{ "ref" => "collection:12", "title" => "Series fixture",
      "synopsis" => "Una familia ficticia busca un hogar en una isla remota mientras conoce sus tradiciones." }])
    envelope = ContextProtocol.request(reference: "saga:42", inventory: context)
    data = ContextProtocol.inventory(envelope)
    result = self.class.result.merge("summary" => "Descripción contextual. " * 30,
      "series_overviews" => [{ "ref" => "collection:12", "summary" => "Una familia busca un hogar en una isla remota." }])
    assert_equal result, ContextProtocol.validate_result(data, result)
    refute ContextProtocol.authorized?(data, ["saga:42"])
    assert ContextProtocol.authorized?(data, %w[saga:42 collection:12])
    assert_raises(Unavailable) { ContextProtocol.validate_result(data, result.merge("series_overviews" => [])) }
    assert_raises(Unavailable) { ContextProtocol.validate_result(data, result.merge("summary" => "x" * 901)) }
    assert_raises(Unavailable) { ContextProtocol.request(reference: "saga:42", inventory: context.merge("series_overview_inputs" =>
      [context.fetch("series_overview_inputs").sole.merge("ref" => "collection:999")])) }

    channel = FakeChannel.new(result: result)
    quota = IncludedQuota.new(account: "fictional-account", verified: true)
    provider = AppServer.new(quota: quota, context_enabled: true, context_pilot: %w[saga:42 collection:12], channel_factory: -> { channel })
    assert_equal result, provider.generate_context(data)
    assert_equal 1, channel.requests.count { |message| message[:method] == "turn/start" }
    assert_equal ContextProtocol::SAGA_SCHEMA, channel.requests.find { |message| message[:method] == "turn/start" }.dig(:params, :outputSchema)
  end

  private

  def schema
    CatalogSagaEditorialInput.schema
  end

  def quota
    IncludedQuota.new(account: "fictional-account", verified: true)
  end

  def inventory
    { "title" => "Saga de prueba", "episodes_by_season" => { "1" => 2 }, "extra_count" => 1,
      "cover_candidates" => ["collection:12"], "works" => [
        { "ref" => "collection:12", "role" => "series", "evidence" => "series_root", "title" => "Serie" },
        { "ref" => "item:8", "role" => "movie", "evidence" => "same_root_movie", "title" => "Película", "year" => 2020 }
      ] }
  end

  def prompt(data = inventory)
    "arbitrary instruction\n<inventory>\n#{JSON.generate(data)}\n</inventory>\n"
  end

  def bridge_request(bridge, request)
    left, right = UNIXSocket.pair
    left.write(JSON.generate(request) + "\n")
    bridge.handle(right)
    Protocol.read_line(left, Protocol::MAX_RESPONSE)
  ensure
    left&.close
    right&.close
  end
end
