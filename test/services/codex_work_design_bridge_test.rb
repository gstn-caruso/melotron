require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/bridge_server")
require Rails.root.join("lib/melotron_codex_saga/app_server")

class CodexWorkDesignBridgeTest < ActiveSupport::TestCase
  Contract = MelotronCodexSaga::WorkProtocol
  Unavailable = MelotronCodexSaga::Unavailable

  class FakeChannel
    attr_reader :requests, :closed

    def initialize(result:, wrong_model: false, secondary: { "usedPercent" => 15 })
      @result, @wrong_model, @secondary = result, wrong_model, secondary
      @requests, @messages = [], []
    end

    def send_message(message)
      @requests << message
      method = message[:method]
      return if method == "initialized"
      result = case method
      when "initialize" then {}
      when "account/read" then { "account" => { "type" => "chatgpt" } }
      when "account/rateLimits/read"
        { "accountId" => "fictional", "ordinaryUsageAllowed" => true, "rateLimits" => {
          "spendControlReached" => false, "rateLimitReachedType" => nil, "credits" => { "hasCredits" => false, "unlimited" => false, "balance" => 0 },
          "primary" => { "usedPercent" => 5 }, "secondary" => @secondary } }
      when "thread/start"
        { "thread" => { "ephemeral" => true, "id" => "fake-thread" }, "isolatedDynamicTools" => true,
          "model" => (@wrong_model ? "gpt-6-luna" : message.fetch(:params).fetch(:model)), "modelProvider" => "openai",
          "approvalPolicy" => "never", "sandbox" => { "type" => "readOnly", "networkAccess" => false }, "environments" => [] }
      when "turn/start" then { "turn" => { "id" => "fake-turn" } }
      else raise "unexpected request"
      end
      @messages << { "id" => message[:id], "result" => result }
      if method == "turn/start"
        @messages << { "method" => "item/completed", "params" => { "threadId" => "fake-thread", "turnId" => "fake-turn",
          "item" => { "type" => "agentMessage", "phase" => "final_answer", "text" => @result.to_json } } }
        @messages << { "method" => "turn/completed", "params" => { "threadId" => "fake-thread", "turn" => { "id" => "fake-turn", "status" => "completed" } } }
      end
    end

    def receive = @messages.shift || raise(Unavailable)
    def close = @closed = true
  end

  test "wire accepts factual inventory only for compatible work references and a closed visual spec" do
    envelope = request
    data = Contract.inventory(envelope)
    assert_equal inventory, data.fetch("inventory")
    assert_equal result, Contract.validate_result(data, result)
    assert_equal %w[item:12 collection:13 saga:14], Contract.pilot_references(%w[item:12 collection:13 saga:14])
    assert_empty Contract.pilot_references(%w[item:12 collection:13 saga:14 item:15])
    assert_empty Contract.pilot_references(["item:0"])
    assert_empty Contract.pilot_references(%w[item:12 item:12])
    assert_raises(Unavailable) { Contract.inventory(envelope.merge("model" => "not-sol")) }
    assert_raises(Unavailable) { Contract.inventory(envelope.merge("locale" => "other")) }
    assert_raises(Unavailable) { Contract.inventory(envelope.merge("reference" => "collection:12")) }
    assert_raises(Unavailable) { Contract.inventory(envelope.merge("inventory" => inventory.merge("profile" => "private"))) }
    assert_raises(Unavailable) { Contract.inventory(envelope.merge("inventory" => inventory.merge("path" => "/outside"))) }
    assert_raises(Unavailable) { Contract.inventory(envelope.merge("inventory" => inventory.merge("works" => []))) }
    assert_raises(Unavailable) { Contract.inventory(envelope.merge("inventory" => inventory.merge("title" => "X" * 251))) }
    assert_raises(Unavailable) { Contract.validate_result(data, result.merge("alt" => "free text")) }
    assert_raises(Unavailable) { Contract.validate_result(data, result.merge("overview_variant" => "arbitrary layout")) }
    assert_raises(Unavailable) { Contract.validate_result(data, result.merge("cover" => result.fetch("cover").merge("palette" => "url(https://invalid)"))) }
    assert_raises(Unavailable) { Contract.validate_result(data, result.merge("cover" => result.fetch("cover").merge("svg" => "<script/>"))) }
    saga = { "title" => "Saga", "kind" => "saga", "works" => [{ "title" => "Film", "kind" => "movie", "year" => 2000 }] }
    assert_equal saga, Contract.inventory(Contract.request(reference: "saga:14", locale: "es", inventory: saga)).fetch("inventory")
    assert_raises(Unavailable) { Contract.request(reference: "saga:14", locale: "es", inventory: saga.merge("works" => [{ "title" => "Episode", "kind" => "episode" }])) }
  end

  test "Sol sends only bounded shared facts, no pilot reference, no tool or model substitution" do
    channel = FakeChannel.new(result: result)
    provider = MelotronCodexSaga::AppServer.new(quota: quota, work_enabled: true, work_pilot: ["item:12"], channel_factory: -> { channel })
    data = Contract.inventory(request)
    assert_equal result, provider.generate_work(data)
    start = channel.requests.find { |message| message[:method] == "thread/start" }.fetch(:params)
    assert_equal "gpt-6.2-sol", start.fetch(:model)
    assert_equal false, start.fetch(:allowProviderModelFallback)
    assert_equal "read-only", start.fetch(:sandbox)
    assert_empty start.fetch(:dynamicTools)
    assert_empty start.fetch(:environments)
    turn = channel.requests.find { |message| message[:method] == "turn/start" }.fetch(:params)
    assert_equal "low", turn.fetch(:effort)
    assert_equal "default", turn.fetch(:serviceTier)
    assert_equal Contract::SCHEMA, turn.fetch(:outputSchema)
    refute_includes turn.fetch(:input).to_json, "item:12"
    assert channel.closed
    [FakeChannel.new(result: result, wrong_model: true), FakeChannel.new(result: result, secondary: nil)].each do |blocked|
      provider = MelotronCodexSaga::AppServer.new(quota: quota, work_enabled: true, work_pilot: ["item:12"], channel_factory: -> { blocked })
      assert_raises(Unavailable) { provider.generate_work(data) }
      assert_not blocked.requests.any? { |message| message[:method] == "turn/start" }
    end
  end

  test "host defaults off and rejects unapproved or excessive pilot refs before any account connection" do
    data = Contract.inventory(request)
    [
      {},
      { work_enabled: true, work_pilot: ["item:99"] },
      { work_enabled: true, work_pilot: %w[item:12 item:13 item:14 item:15] }
    ].each do |options|
      provider = MelotronCodexSaga::AppServer.new(quota: quota, **options, channel_factory: -> { raise "unexpected provider contact" })
      assert_raises(Unavailable) { provider.generate_work(data) }
    end
  end

  test "private bridge dispatches Sol only for allowed refs, never drains shared budget on rejected requests" do
    channel = FakeChannel.new(result: result)
    provider = MelotronCodexSaga::AppServer.new(quota: quota, work_enabled: true, work_pilot: ["item:12"], channel_factory: -> { channel })
    server = MelotronCodexSaga::BridgeServer.new(path: "/unused", provider: provider)
    21.times { assert_equal({ "error" => "unavailable" }, bridge_request(server, request.merge("reference" => "item:99"))) }
    assert_empty channel.requests
    assert_equal({ "result" => result }, bridge_request(server, request))
    assert_equal 1, channel.requests.count { |message| message[:method] == "turn/start" }
    assert_equal({ "error" => "unavailable" }, bridge_request(server, request.merge("model" => "gpt-6-luna")))
    assert_equal 1, channel.requests.count { |message| message[:method] == "turn/start" }
  end

  test "v2 only admits fixed template and exact poster color, preserves v1 and quota gate" do
    data_inventory = inventory.merge("poster_palette" => "amber", "background_templates" => Contract::BACKGROUND_TEMPLATES)
    envelope = Contract.request(reference: "item:12", locale: "es", inventory: data_inventory)
    assert_equal 2, envelope["version"]
    data = Contract.inventory(envelope)
    valid = result.merge("background" => { "template" => "feudal_japan", "palette" => "amber" })
    assert_equal valid, Contract.validate_result(data, valid)
    neutral_only = Contract.inventory(Contract.request(reference: "item:12", locale: "es",
      inventory: data_inventory.merge("background_templates" => ["neutral"])))
    assert_equal "neutral", Contract.validate_result(neutral_only, valid).dig("background", "template")
    assert_raises(Unavailable) { Contract.request(reference: "item:12", locale: "es", inventory: data_inventory.except("background_templates")) }
    assert_raises(Unavailable) { Contract.request(reference: "item:12", locale: "es", inventory: data_inventory.merge("background_templates" => ["feudal_japan"])) }

    assert_raises(Unavailable) { Contract.inventory(envelope.merge("version" => 1)) }
    assert_raises(Unavailable) { Contract.validate_result(data, result) }
    assert_raises(Unavailable) { Contract.validate_result(data, valid.merge("background" => { "template" => "feudal_japan", "palette" => "ocean" })) }
    assert_raises(Unavailable) { Contract.validate_result(data, valid.merge("background" => { "template" => "url(https://bad)", "palette" => "amber" })) }
    saga = { "title" => "Synthetic saga", "kind" => "saga", "poster_palette" => "amber", "background_templates" => ["neutral"],
      "works" => [{ "title" => "Film", "kind" => "movie", "year" => 2000 }] }
    assert_equal 2, Contract.request(reference: "saga:14", locale: "es", inventory: saga)["version"]

    channel = FakeChannel.new(result: valid)
    provider = MelotronCodexSaga::AppServer.new(quota: quota, work_enabled: true, work_pilot: ["item:12"], channel_factory: -> { channel })
    assert_equal valid, provider.generate_work(data)
    turn = channel.requests.find { |message| message[:method] == "turn/start" }.fetch(:params)
    assert_equal Contract::BACKGROUND_SCHEMA, turn.fetch(:outputSchema)
    refute_includes turn.fetch(:input).to_json, "item:12"
    blocked = FakeChannel.new(result: valid, secondary: nil)
    provider = MelotronCodexSaga::AppServer.new(quota: quota, work_enabled: true, work_pilot: ["item:12"], channel_factory: -> { blocked })
    assert_raises(Unavailable) { provider.generate_work(data) }
    assert_not blocked.requests.any? { |message| message[:method] == "turn/start" }
  end

  private

  def quota
    MelotronCodexSaga::IncludedQuota.new(account: "fictional", verified: true)
  end

  def inventory
    { "title" => "Film fixture", "kind" => "movie", "year" => 2001, "synopsis" => "Factual catalogue description",
      "genres" => ["Drama"] }
  end

  def request
    Contract.request(reference: "item:12", locale: "es", inventory: inventory)
  end

  def result
    { "overview_variant" => "editorial", "cover" => { "palette" => "ocean", "motif" => "waves", "typography" => "minimal" } }
  end

  def bridge_request(server, request)
    left, right = UNIXSocket.pair
    left.write(JSON.generate(request) + "\n")
    server.handle(right)
    MelotronCodexSaga::Protocol.read_line(left, 4096)
  ensure
    left&.close
    right&.close
  end
end
