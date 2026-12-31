require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/app_server")
require Rails.root.join("lib/melotron_codex_saga/bridge_server")
require Rails.root.join("lib/melotron_codex_saga/bridge_client")

class MusicResearchBridgeTest < ActiveSupport::TestCase
  include MelotronCodexSaga
  SEED = "11111111-aaaa-aaaa-aaaa-111111111111"
  ARTIST = "22222222-aaaa-aaaa-aaaa-222222222222"
  TRACK = "33333333-aaaa-aaaa-aaaa-333333333333"
  Contract = MusicResearchProtocol
  TOKENS = {"inputTokens"=>581,"cachedInputTokens"=>0,"outputTokens"=>19,"reasoningOutputTokens"=>0,"totalTokens"=>600}.freeze

  class Sources
    attr_reader :calls
    def initialize = @calls = []
    def artist(id)
      @calls << [:artist, id]
      { "artist_id" => id, "name" => id == SEED ? "Seed" : "Candidate", "genres" => ["jazz"], "relations" => [] }
    end
    def similar(id)
      @calls << [:similar, id]
      [{ "artist_id" => ARTIST, "name" => "Candidate", "seed_artist_id" => id,
        "relation" => "listenbrainz_similar_artist", "sample_recording_id" => TRACK, "sample_recording_listens" => 42 }]
    end
  end

  class Channel
    attr_reader :messages, :requests
    def initialize(callbacks:, selection:, secondary: { "usedPercent" => 20 }, late: [])
      @callbacks, @selection, @secondary, @late = callbacks, selection, secondary, late
      @messages, @requests = [], []
    end
    def send_message(message)
      @requests << message
      return unless message[:method]
      result = case message[:method]
      when "initialize" then {}
      when "initialized" then return
      when "account/read" then { "account" => { "type" => "chatgpt" } }
      when "account/rateLimits/read"
        { "accountId" => "fake-account", "ordinaryUsageAllowed" => true,
          "rateLimits" => { "primary" => { "usedPercent" => 10 }, "secondary" => @secondary,
            "spendControlReached" => false, "rateLimitReachedType" => nil,
            "credits" => { "hasCredits" => false, "unlimited" => false, "balance" => 0 } } }
      when "thread/start"
        { "thread" => { "id" => "thread", "ephemeral" => true }, "isolatedDynamicTools" => true,
          "model" => message.fetch(:params).fetch(:model), "modelProvider" => "openai", "approvalPolicy" => "never",
          "sandbox" => { "type" => "readOnly", "networkAccess" => false }, "environments" => [] }
      when "turn/start" then { "turn" => { "id" => "turn" } }
      when "turn/interrupt" then {}
      else raise "Unexpected method"
      end
      @messages << { "id" => message[:id], "result" => result }
      if message[:method] == "turn/start"
        @messages.concat(@callbacks)
        @messages << { "method" => "item/completed", "params" => { "threadId" => "thread", "turnId" => "turn",
          "item" => { "type" => "agentMessage", "phase" => "final_answer", "text" => @selection.to_json } } }
        @messages << { "method" => "turn/completed", "params" => { "threadId" => "thread", "turn" => { "id" => "turn", "status" => "completed" } } }
        @messages.concat(@late)
      end
    end
    def receive = @messages.shift || raise(MelotronCodexSaga::Unavailable)
    def close = nil
  end

  test "director public research uses the existing ledger contract, strict quota and exact pilot" do
    identity = "Q100"
    person = ->(id) { { "provider" => "wikidata", "id" => id } }
    own = { "qid" => "Q10", "id" => "tt1111111", "title" => "Own fixture", "kind" => "movie",
      "year" => 1990, "directors" => [person.call(identity)] }
    related = { "qid" => "Q20", "id" => "tt2222222", "title" => "Other fixture", "kind" => "movie",
      "year" => 1995, "directors" => [person.call("Q200")], "facts" => [{ "type" => "tag", "value" => "Memory", "qid" => "Q900" }] }
    calls = []
    sources = Object.new
    sources.define_singleton_method(:filmography) { |id| calls << [:own, id]; { "works" => [own], "truncated" => false } }
    sources.define_singleton_method(:related) { |id| calls << [:related, id]; [related] }
    input = EntityResearchProtocol.inventory(EntityResearchProtocol.request(reference: "director:Q100"))
    selection = { "selections" => [{ "id" => "tt2222222", "evidence" => [0] }] }
    channel = Channel.new(callbacks: [callback("director_catalog", {}, 10), usage(TOKENS)], selection: selection)
    app = AppServer.new(quota: quota, entity_research_enabled: true, director_research_pilot: ["director:Q100"],
      director_research_sources_factory: -> { sources }, channel_factory: -> { channel })
    receipt = app.generate_entity_research(input)
    assert_equal [own], receipt.fetch("publication").fetch("filmography")
    assert_equal [related], receipt.fetch("publication").fetch("recommendations")
    assert_equal [[:own, identity], [:related, identity]], calls
    assert_equal({ "turn_started" => true, "tokens" => TOKENS }, receipt.fetch("attempt"))
    assert_equal "medium", channel.requests.find { |message| message[:method] == "turn/start" }.fetch(:params).fetch(:effort)
    start = channel.requests.find { |message| message[:method] == "thread/start" }.fetch(:params)
    assert_equal ["director_catalog"], start.fetch(:dynamicTools).pluck(:name)
    refute start.fetch(:allowProviderModelFallback)
    calls.clear
    denied = Channel.new(callbacks: [], selection: selection, secondary: nil)
    permissive = IncludedQuota.new(account: "fake-account", verified: true, allow_reported_null_secondary: true)
    app = AppServer.new(quota: quota, entity_research_quota: permissive, entity_research_enabled: true, director_research_pilot: ["director:Q100"],
      director_research_sources_factory: -> { sources }, channel_factory: -> { denied })
    assert_raises(EntityResearchFailure) { app.generate_entity_research(input) }
    assert_empty calls
    refute denied.requests.any? { |message| message[:method] == "thread/start" }
    disabled = AppServer.new(quota: quota, entity_research_enabled: true, channel_factory: -> { raise "not authorized" })
    assert_raises(EntityResearchFailure) { disabled.generate_entity_research(input) }
  end

  test "one isolated turn can select public lookup tools and publish only observed evidence" do
    sources = Sources.new
    channel = Channel.new(callbacks: [callback("similar_artists", {}, 10), callback("artist_context", { "artist_id" => ARTIST }, 11)], selection: selection)
    packet = provider(channel, sources).generate_research(data)
    assert_equal "Seed", packet.fetch("seed_name")
    candidate = packet.fetch("recommendations").sole
    assert_equal ARTIST, candidate.fetch("artist_id")
    assert_equal %w[listenbrainz_similar_artist shared_genre], candidate.fetch("evidence").pluck("relation")
    assert_equal [[:artist, SEED], [:similar, SEED], [:artist, ARTIST]], sources.calls
    start = channel.requests.find { |message| message[:method] == "thread/start" }.fetch(:params)
    assert_equal %w[similar_artists artist_context], start.fetch(:dynamicTools).pluck(:name)
    assert_equal true, start.fetch(:isolatedDynamicTools)
    assert_empty start.fetch(:environments)
    assert_equal "read-only", start.fetch(:sandbox)
    assert_equal 1, channel.requests.count { |message| message[:method] == "turn/start" }
    assert_equal "gpt-6.2-sol",start.fetch(:model)
    assert_equal "medium",channel.requests.find { |message| message[:method]=="turn/start" }.fetch(:params).fetch(:effort)
    assert_equal 2, channel.requests.count { |message| [10, 11].include?(message[:id]) && message[:result] }
  end

  test "foreign callbacks arbitrary tools and unobserved candidate IDs cannot reach public sources" do
    [
      callback("shell", {}, 12),
      callback("similar_artists", { "url" => "http://localhost" }, 12),
      callback("artist_context", { "artist_id" => ARTIST }, 12),
      callback("similar_artists", {}, 12, thread: "other"),
      callback("similar_artists", {}, 12, turn: "other")
    ].each do |message|
      sources = Sources.new
      channel = Channel.new(callbacks: [message], selection: selection)
      assert_raises(Uncertain) { provider(channel, sources).generate_research(data) }
      assert_empty sources.calls
      assert channel.requests.any? { |request| request[:method] == "turn/interrupt" }
    end
  end

  test "unverified quota and unauthorized scope block before any public search or inference" do
    sources = Sources.new
    channel = Channel.new(callbacks: [callback("similar_artists", {}, 10)], selection: selection, secondary: nil)
    assert_raises(UnverifiedQuotaWindow) { provider(channel, sources).generate_research(data) }
    assert_empty sources.calls
    refute channel.requests.any? { |request| request[:method] == "thread/start" }
    assert_raises(Unavailable) { AppServer.new(quota: quota, channel_factory: -> { raise "should not connect" }).generate_research(data) }
  end

  test "reported null exception authorizes only distinct scheduled entity request, never legacy or disabled agents" do
    sources = Sources.new
    relaxed = IncludedQuota.new(account: "fake-account", verified: true, allow_reported_null_secondary: true)
    channel = Channel.new(callbacks: [callback("similar_artists", {}, 10)], selection: selection, secondary: nil)
    provider = AppServer.new(quota: quota, entity_research_quota: relaxed, entity_research_enabled: true,
      research_enabled: true, research_pilot: [SEED], research_sources_factory: -> { sources }, channel_factory: -> { channel })
    assert_raises(UnverifiedQuotaWindow) { provider.generate_research(data) }
    assert_empty sources.calls
    refute channel.requests.any? { |message| message[:method] == "thread/start" }

    entity = EntityResearchProtocol.inventory(EntityResearchProtocol.request(artist_id: SEED))
    channel = Channel.new(callbacks: [usage(TOKENS.merge("totalTokens"=>999), thread: "other"),
      usage(TOKENS.merge("totalTokens"=>998), turn: "other"), usage(TOKENS.merge("inputTokens"=>"581")),
      callback("similar_artists", {}, 10), callback("artist_context", {"artist_id"=>ARTIST}, 11), usage(TOKENS)], selection: selection, secondary: nil)
    provider = AppServer.new(quota: quota, entity_research_quota: relaxed, entity_research_enabled: true,
      research_sources_factory: -> { sources }, channel_factory: -> { channel })
    receipt = provider.generate_entity_research(entity)
    assert_equal "medium",channel.requests.find { |message| message[:method]=="turn/start" }.fetch(:params).fetch(:effort)
    assert_equal ARTIST, receipt.fetch("publication").fetch("recommendations").sole.fetch("artist_id")
    assert_equal({"turn_started"=>true,"tokens"=>TOKENS}, receipt.fetch("attempt"))
    assert_equal 1, channel.requests.count { |message| message[:method] == "turn/start" }

    assert_raises(Unavailable) { AppServer.new(quota: quota, entity_research_quota: relaxed, channel_factory: -> { raise "unexpected connection" }).generate_entity_research(entity) }
    assert_raises(Unavailable) { EntityResearchProtocol.request(artist_id: SEED, reference: "movie:tt1000001") }
    assert_raises(Unavailable) { EntityResearchProtocol.inventory(EntityResearchProtocol.request(reference: "movie:tt1000001").merge("wikidata_qid"=>nil)) }
    blocked_channel = Channel.new(callbacks: [], selection: selection, secondary: nil)
    blocked_error = assert_raises(EntityResearchFailure) do
      AppServer.new(quota: quota, entity_research_enabled: true, channel_factory: -> { blocked_channel }).generate_entity_research(entity)
    end
    assert_equal({"turn_started"=>false,"tokens"=>nil}, blocked_error.attempt)
    refute blocked_error.uncertain
    refute blocked_channel.requests.any? { |message| message[:method] == "thread/start" }
  end

  test "entity receipt roundtrips over private socket; late official counters are captured" do
    sources = Sources.new
    channel = Channel.new(callbacks: [callback("similar_artists", {}, 10), callback("artist_context", {"artist_id"=>ARTIST}, 11)],
      selection: selection, late: [usage(TOKENS)])
    provider = AppServer.new(quota: quota, entity_research_enabled: true,
      research_sources_factory: -> { sources }, channel_factory: -> { channel })
    Dir.mktmpdir do |dir|
      path = File.join(dir,"test.sock")
      server = Thread.new { BridgeServer.new(path: path, provider: provider).run }
      begin
        Timeout.timeout(2) { sleep 0.01 until File.socket?(path) && (File.stat(path).mode & 0o777) == 0o600 }
        result = BridgeClient.new(path:path).generate(EntityResearchProtocol.request(artist_id:SEED))
        assert_equal TOKENS, result.fetch("attempt").fetch("tokens")
        assert_equal ARTIST, result.fetch("publication").fetch("recommendations").sole.fetch("artist_id")
      ensure
        server.kill
        server.join
      end
    end
  end

  test "uncertain entity failure transports official usage and cooldown, and bridge stops subsequent turns" do
    sources = ScreenSources.new
    sources.define_singleton_method(:resolve) { |*| raise ProviderCooldown.new("wikidata", 7200) }
    channel = Channel.new(callbacks: [usage(TOKENS), callback("related_works", {"relation"=>"director"},10)], selection: {"recommendations"=>[]})
    provider = AppServer.new(quota: quota, entity_research_enabled: true,
      screen_research_sources_factory: -> { sources }, channel_factory: -> { channel })
    Dir.mktmpdir do |dir|
      path = File.join(dir,"test.sock")
      server = Thread.new { BridgeServer.new(path:path, provider:provider).run }
      begin
        Timeout.timeout(2) { sleep 0.01 until File.socket?(path) && (File.stat(path).mode & 0o777) == 0o600 }
        envelope = EntityResearchProtocol.request(reference:"movie:tt1000001")
        error = assert_raises(EntityResearchFailure) { BridgeClient.new(path:path).generate(envelope) }
        assert_equal TOKENS, error.attempt.fetch("tokens")
        assert_equal ["wikidata",7200], [error.cooldown.group,error.cooldown.seconds]
        assert error.uncertain
        assert_raises(Unavailable) { BridgeClient.new(path:path).generate(envelope) }
        assert_equal 1, channel.requests.count { |message| message[:method] == "turn/start" }
      ensure
        server.kill
        server.join
      end
    end
  end

  test "invalid model evidence cannot be published even after valid public research" do
    sources = Sources.new
    invalid = { "recommendations" => [{ "artist_id" => ARTIST, "evidence_refs" => ["forged"] }] }
    channel = Channel.new(callbacks: [callback("similar_artists", {}, 10)], selection: invalid)
    assert_raises(Unavailable) { provider(channel, sources).generate_research(data) }
    assert_equal [[:artist, SEED], [:similar, SEED]], sources.calls
  end

  class ScreenSources
    attr_reader :calls
    def initialize = @calls = []
    def resolve(imdb, kind:)
      @calls << [imdb, kind]
      { "qid" => "Q1", "name" => "Seed film" }
    end
    def discover(qid, relation:)
      @calls << [qid, relation]
      case relation
      when "director"
        [{ "qid" => "Q2", "title" => "Other film", "kind" => "movie", "imdb_id" => "tt1000002", "year" => 2020,
          "evidence" => [{ "relation" => "director", "value_id" => "Q99", "label" => "Director" }] }]
      when "subject"
        [{ "qid" => "Q3", "title" => "Documentary", "kind" => "documentary", "imdb_id" => "tt1000003",
          "evidence" => [{ "relation" => "subject", "value_id" => "Q98", "label" => "Topic" }] }]
      when "music"
        [{ "qid" => "Q4", "title" => "Soundtrack", "kind" => "music", "external_id" => ARTIST,
          "evidence" => [{ "relation" => "soundtrack", "value_id" => "Q4", "label" => "Soundtrack" }] },
          { "qid" => "Q6", "title" => "Composer", "kind" => "artist", "external_id" => TRACK,
          "evidence" => [{ "relation" => "composer", "value_id" => "Q6", "label" => "Composer" }] }]
      when "video"
        [{ "qid" => "Q5", "title" => "Video analysis", "kind" => "web_video", "external_id" => "abcdefghijk",
          "evidence" => [{ "relation" => "video_about", "value_id" => "Q5", "label" => "Video analysis" }] }]
      else []
      end
    end
  end

  test "same isolated research client lets Sol choose varied screen music and video evidence in one turn" do
    sources = ScreenSources.new
    contract = ScreenResearchProtocol
    data = contract.inventory(contract.request(reference: "movie:tt1000001"))
    callbacks = %w[director subject music video].each_with_index.map { |relation, index| callback("related_works", { "relation" => relation }, 10 + index) }
    selection = { "recommendations" => [2, 3, 4, 6, 5].each_with_index.map { |number, index| { "candidate_qid" => "Q#{number}", "evidence_refs" => ["e#{index + 1}"] } } }
    channel = Channel.new(callbacks: callbacks, selection: selection)
    provider = AppServer.new(quota: quota, screen_research_enabled: true, screen_research_pilot: ["movie:tt1000001"],
      screen_research_sources_factory: -> { sources }, channel_factory: -> { channel })
    packet = provider.generate_screen_research(data)
    assert_equal %w[music artist web_video movie documentary], packet.fetch("recommendations").pluck("kind")
    assert_equal "gpt-6.2-sol",channel.requests.find { |message| message[:method]=="thread/start" }.fetch(:params).fetch(:model)
    assert_equal "medium",channel.requests.find { |message| message[:method]=="turn/start" }.fetch(:params).fetch(:effort)
    assert_equal %w[soundtrack composer video_about director subject], packet.fetch("recommendations").map { |candidate| candidate.fetch("evidence").sole.fetch("relation") }
    assert_equal [["tt1000001", "movie"], ["Q1", "director"], ["Q1", "subject"], ["Q1", "music"], ["Q1", "video"]], sources.calls
    assert_equal ["related_works", "work_context"], channel.requests.find { |message| message[:method] == "thread/start" }.fetch(:params).fetch(:dynamicTools).pluck(:name)
    assert_equal 1, channel.requests.count { |message| message[:method] == "turn/start" }
    assert_equal "https://www.youtube.com/watch?v=abcdefghijk", packet.fetch("recommendations").find { |row| row.fetch("kind") == "web_video" }.fetch("external_url")
    assert_raises(Unavailable) do
      contract.validate_result(data, packet.merge("recommendations" => packet.fetch("recommendations") + [packet.fetch("recommendations").first]))
    end
  end

  test "verified persisted seed reaches the isolated tool in the same relation request and never resolves again" do
    sources = ScreenSources.new
    sources.define_singleton_method(:resolve) { |*| raise "redundant identity lookup" }
    sources.define_singleton_method(:discover_verified) do |qid, imdb:, kind:, relation:|
      @calls << [qid, imdb, kind, relation]
      [{ "qid" => qid, "name" => "Seed" }, discover(qid, relation: relation)]
    end
    contract = ScreenResearchProtocol
    data = contract.inventory(contract.request(reference: "movie:tt1000001", wikidata_qid: "Q1"))
    channel = Channel.new(callbacks: [callback("related_works", {"relation" => "director"}, 10)],
      selection: {"recommendations" => [{"candidate_qid" => "Q2", "evidence_refs" => ["e1"]}]})
    provider = AppServer.new(quota: quota, screen_research_enabled: true, screen_research_pilot: ["movie:tt1000001"],
      screen_research_sources_factory: -> { sources }, channel_factory: -> { channel })
    packet = provider.generate_screen_research(data)
    assert_equal "Q1", packet.fetch("seed_qid")
    assert_equal "Other film", packet.fetch("recommendations").sole.fetch("title")
    assert_equal [["Q1", "tt1000001", "movie", "director"], ["Q1", "director"]], sources.calls
    assert_raises(Unavailable) { contract.validate_result(data, packet.merge("seed_qid" => "Q8")) }
    assert_raises(Unavailable) { contract.request(reference: "movie:tt1000001", wikidata_qid: "https://example.com") }
  end

  test "screen tools reject free query or unauthorized reference before source calls" do
    data = ScreenResearchProtocol.inventory(ScreenResearchProtocol.request(reference: "movie:tt1000001"))
    sources = ScreenSources.new
    channel = Channel.new(callbacks: [callback("related_works", { "relation" => "http://localhost" }, 10)],
      selection: { "recommendations" => [] })
    provider = AppServer.new(quota: quota, screen_research_enabled: true, screen_research_pilot: ["movie:tt1000001"],
      screen_research_sources_factory: -> { sources }, channel_factory: -> { channel })
    assert_raises(Uncertain) { provider.generate_screen_research(data) }
    assert_empty sources.calls
    unauthorized = AppServer.new(quota: quota, screen_research_enabled: true, screen_research_pilot: ["movie:tt1000002"],
      screen_research_sources_factory: -> { raise "should not create source" }, channel_factory: -> { raise "should not connect" })
    assert_raises(Unavailable) { unauthorized.generate_screen_research(data) }
  end

  test "provider throttling survives the isolated callback path as safe timed cooldown, without retry" do
    sources = ScreenSources.new
    sources.define_singleton_method(:resolve) { |*| raise ProviderCooldown.new("wikidata", 7200) }
    contract = EntityResearchProtocol
    channel = Channel.new(callbacks: [usage(TOKENS), callback("related_works", {"relation"=>"director"}, 10)], selection: {"recommendations"=>[]})
    provider = AppServer.new(quota: quota, entity_research_enabled: true,
      screen_research_sources_factory: -> { sources }, channel_factory: -> { channel })
    error = assert_raises(EntityResearchFailure) { provider.generate_entity_research(contract.inventory(contract.request(reference: "movie:tt1000001"))) }
    assert_equal ["wikidata",7200], [error.cooldown.group,error.cooldown.seconds]
    assert_equal({"turn_started"=>true,"tokens"=>TOKENS}, error.attempt)
    assert error.uncertain
    assert_equal 1, channel.requests.count { |message| message[:method] == "turn/start" }
    assert_raises(Unavailable) { ProviderCooldown.new("http://localhost", 7200) }
  end

  test "Wikipedia context is limited to verified ledger identities and cannot manufacture evidence" do
    sources = ScreenSources.new
    sources.define_singleton_method(:context) do |id, label|
      @calls << [id, label]
      {"qid"=>id, "context"=>"Public context", "source"=>"https://en.wikipedia.org/?curid=12"}
    end
    research = ScreenResearch.new("movie:tt1000001", sources: sources)
    research.call("related_works", {"relation"=>"director"})
    assert_equal "Q2", research.call("work_context", {"qid"=>"Q2"}).fetch("qid")
    assert_equal ["Q2","Other film"], sources.calls.last
    assert_raises(Unavailable) { research.call("work_context", {"qid"=>"Q99"}) }
    assert_raises(Unavailable) do
      research.publish({"recommendations"=>[{"candidate_qid"=>"Q2","evidence_refs"=>["made-up-wikipedia-fact"]}]})
    end
    assert_equal 3, sources.calls.size
  end

  test "expanded screen motive vocabulary does not expand lookup budget" do
    sources = ScreenSources.new
    research = ScreenResearch.new("movie:tt1000001", sources: sources)
    %w[director subject franchise music video].each { |relation| research.call("related_works", { "relation" => relation }) }
    assert_raises(Unavailable) { research.call("related_works", { "relation" => "adaptation" }) }
    assert_equal 6, sources.calls.size
  end

  class TVResearchChannel < Channel
    def receive
      sleep(10) if @messages.empty?
      super
    end
  end

  TV_EPOCH = {"pid"=>11,"boot_id"=>"12345678-1234-1234-1234-123456789abc","start_ticks"=>1024}.freeze

  def with_tv_journal(directory)
    path = File.join(directory,"turns.jsonl")
    observations = [0,2].map do |offset|
      {"epoch"=>TV_EPOCH,"observed_at"=>Time.utc(2026,12,30,20,30,offset).iso8601,"active_turns"=>0,
        "queued_requests"=>0,"pending_requests"=>0,"in_flight_requests"=>1}
    end
    header = {"event"=>"reviewed_start","version"=>1,"historical"=>nil,"admissions_paused_attested"=>true,"observations"=>observations}
    File.open(path,File::WRONLY|File::CREAT|File::EXCL,0o600){|file|file.puts(header.to_json)}
    journal = DurableTurnJournal.new(path)
    yield journal,path
  ensure
    journal&.close
  end

  test "TV job checks host without a turn, then uses the isolated bridge and exact attempt receipt" do
    row = {"country"=>"AR","qid"=>"Q123","name"=>"Fixture station","official_url"=>"https://fixture.example/live",
      "provider"=>"youtube_video","provider_id"=>"abcdefghijk","source_url"=>"https://www.wikidata.org/wiki/Q123"}
    sources = Object.new
    sources.define_singleton_method(:page) do |country,cursor:|
      raise "wrong country" unless country=="AR"
      {"stations"=>%w[Q123 Q4 Q5 Q999],"rows"=>[row],"next_cursor"=>"Q999"}
    end
    status = TVResearchChannel.new(callbacks:[],selection:{"selection"=>[]})
    turn = TVResearchChannel.new(callbacks:[callback("television_candidates",{},10),usage(TOKENS)],
      selection:{"selection"=>["Q123:youtube_video:abcdefghijk"]})
    channels = [status,turn]
    keys = %w[MELOTRON_TV_RESEARCH_ENABLED MELOTRON_TV_RESEARCH_SOCKET MELOTRON_TV_RESEARCH_COUNTRIES]
    previous = ENV.to_h.slice(*keys)
    Dir.mktmpdir do |dir|
      with_tv_journal(dir) do |journal,journal_path|
        provider = AppServer.new(quota:quota, journal:journal, epoch_resolver:->(_){TV_EPOCH}, television_research_enabled:true,
          television_research_countries:["AR"], television_research_sources_factory:-> {sources}, channel_factory:-> {channels.shift || raise("unexpected channel")})
        path = File.join(dir,"test.sock")
        ENV.update("MELOTRON_TV_RESEARCH_ENABLED"=>"1","MELOTRON_TV_RESEARCH_SOCKET"=>path,"MELOTRON_TV_RESEARCH_COUNTRIES"=>"AR")
        server = Thread.new {BridgeServer.new(path:path,provider:provider,journal:journal).run}
        begin
          Timeout.timeout(2){sleep 0.01 until File.socket?(path)&&(File.stat(path).mode&0o777)==0o600}
          assert ResearchTelevisionChannelsJob.perform_now(country:"AR")
          attempt = TelevisionResearchAttempt.sole
          assert_equal "completed",attempt.state
          assert_equal TOKENS,attempt.tokens
          assert_equal "Q999",attempt.cursor_next
          assert_equal "pending",TelevisionChannelCandidate.sole.state
          refute TelevisionChannel.exists?(official_url:row["official_url"])
          refute status.requests.any?{|message| %w[thread/start turn/start].include?(message[:method])}
          start = turn.requests.find{|message|message[:method]=="thread/start"}.fetch(:params)
          assert_equal ["television_candidates"],start.fetch(:dynamicTools).pluck(:name)
          assert_equal "gpt-6.2-sol",start.fetch(:model)
          refute start.fetch(:allowProviderModelFallback)
          assert_equal 1,turn.requests.count{|message|message[:method]=="turn/start"}
          assert_equal %w[reviewed_start intent ack terminal],File.readlines(journal_path).map{|line|JSON.parse(line)["event"]}
        ensure
          server.kill
          server.join
        end
      end
    end
  ensure
    keys.each{|key|ENV[key]=previous[key]}
  end

  test "TV readiness rejects secondary null, changed epoch and absent journal without writing or opening a thread" do
    data = {"country"=>"AR","cursor"=>nil,"known"=>[],"observed"=>nil}
    denied = TVResearchChannel.new(callbacks:[],selection:{"selection"=>[]},secondary:nil)
    permissive = IncludedQuota.new(account:"fake-account",verified:true,allow_reported_null_secondary:true)
    Dir.mktmpdir do |dir|
      with_tv_journal(dir) do |journal,path|
        state=File.read(path)
        app=AppServer.new(quota:quota,entity_research_quota:permissive,journal:journal,epoch_resolver:->(_){TV_EPOCH},
          television_research_enabled:true,television_research_countries:["AR"],channel_factory:-> {denied})
        assert_empty app.television_research_ready_countries({"countries"=>["AR"]})
        error=assert_raises(EntityResearchFailure){app.generate_television_research(data)}
        refute error.attempt.fetch("turn_started")
        refute denied.requests.any?{|msg|msg[:method]=="thread/start"}
        assert_equal state,File.read(path)
        changed=TVResearchChannel.new(callbacks:[],selection:{"selection"=>[]})
        app=AppServer.new(quota:quota,journal:journal,epoch_resolver:->(_){TV_EPOCH.merge("start_ticks"=>2048)},
          television_research_enabled:true,television_research_countries:["AR"],channel_factory:-> {changed})
        assert_empty app.television_research_ready_countries({"countries"=>["AR"]})
        refute changed.requests.any?{|msg|msg[:method]=="thread/start"}
        assert_equal state,File.read(path)
      end
    end
    disabled=AppServer.new(quota:quota,channel_factory:-> {raise("unexpected connection")})
    assert_empty disabled.television_research_ready_countries({"countries"=>["AR"]})
    assert_raises(EntityResearchFailure){disabled.generate_television_research(data)}
  end

  test "TV empty page advances without a thread or a new journal intent" do
    source=Object.new
    source.define_singleton_method(:page){|country,cursor:| {"stations"=>%w[Q1 Q2 Q3 Q99],"rows"=>[],"next_cursor"=>"Q99"}}
    channel=TVResearchChannel.new(callbacks:[],selection:{"selection"=>[]})
    Dir.mktmpdir do |dir|
      with_tv_journal(dir) do |journal,path|
        original=File.read(path)
        provider=AppServer.new(quota:quota,journal:journal,epoch_resolver:->(_){TV_EPOCH},television_research_enabled:true,
          television_research_countries:["AR"],television_research_sources_factory:-> {source},channel_factory:-> {channel})
        packet=provider.generate_television_research({"country"=>"AR","cursor"=>nil,"known"=>[],"observed"=>nil})
        assert_equal [],packet.dig("publication","candidates")
        assert_equal "Q99",packet.dig("publication","next_cursor")
        assert_empty packet.dig("publication","observation","identities")
        assert_equal({"turn_started"=>false,"tokens"=>nil},packet.fetch("attempt"))
        refute channel.requests.any?{|msg|%w[thread/start turn/start].include?(msg[:method])}
        assert_equal original,File.read(path)
      end
    end
  end

  test "TV rechecks quota after public preflight and does not start a turn if it became unknown" do
    row={"country"=>"AR","qid"=>"Q123","name"=>"Fixture","official_url"=>"https://fixture.example","provider"=>"youtube_video",
      "provider_id"=>"abcdefghijk","source_url"=>"https://www.wikidata.org/wiki/Q123"}
    source=Object.new
    calls=[]
    source.define_singleton_method(:page){|country,cursor:|calls<<country;{"stations"=>%w[Q123 Q2 Q3 Q99],"rows"=>[row],"next_cursor"=>"Q99"}}
    channel=TVResearchChannel.new(callbacks:[],selection:{"selection"=>[]})
    original_send=channel.method(:send_message)
    channel.define_singleton_method(:send_message) do |message|
      if message[:method]=="account/rateLimits/read" && @requests.any?{|request|request[:method]=="account/rateLimits/read"}
        @secondary=nil
      end
      original_send.call(message)
    end
    Dir.mktmpdir do |dir|
      with_tv_journal(dir) do |journal,path|
        previous=File.read(path)
        provider=AppServer.new(quota:quota,journal:journal,epoch_resolver:->(_){TV_EPOCH},television_research_enabled:true,
          television_research_countries:["AR"],television_research_sources_factory:-> {source},channel_factory:-> {channel})
        error=assert_raises(EntityResearchFailure){provider.generate_television_research({"country"=>"AR","cursor"=>nil,"known"=>[],"observed"=>nil})}
        assert_equal ["AR"],calls
        refute error.attempt.fetch("turn_started")
        refute channel.requests.any?{|msg|%w[thread/start turn/start].include?(msg[:method])}
        assert_equal previous,File.read(path)
      end
    end
  end


  test "TV status refuses exhausted host capacity without claiming a call or changing the journal" do
    Dir.mktmpdir do |dir|
      with_tv_journal(dir) do |journal,path|
        provider=Object.new
        ready_calls=[]
        provider.define_singleton_method(:television_research_ready_countries) { |data| ready_calls << data; data.fetch("countries") }
        provider.define_singleton_method(:television_research_allowed?) { |_| true }
        provider.define_singleton_method(:generate_television_research) do |data|
          research=TelevisionResearch.new(data,sources:Object.new.tap do |source|
            source.define_singleton_method(:page) { |_,cursor:| {"stations"=>[],"rows"=>[],"next_cursor"=>nil} }
          end)
          {"publication"=>research.prepare,"attempt"=>{"turn_started"=>false,"tokens"=>nil}}
        end
        bridge=BridgeServer.new(path:File.join(dir,"test.sock"),provider:provider,journal:journal)
        status_request=TelevisionResearchProtocol.status_request(countries:["AR"])
        original=File.binread(path)
        3.times { assert_equal ["AR"], bridge_packet(bridge,status_request).dig("result","ready_countries") }
        BridgeServer::MAX_CALLS_PER_HOUR.times do
          assert bridge_packet(bridge,TelevisionResearchProtocol.request(country:"AR")).key?("result")
        end
        assert_equal [],bridge_packet(bridge,status_request).dig("result","ready_countries")
        assert_equal 3,ready_calls.size
        assert_equal "entity_research_failed",bridge_packet(bridge,TelevisionResearchProtocol.request(country:"AR"))["error"]
        assert_equal original,File.binread(path)
      end
    end
  end

  test "an unexpected TV status failure leaves journal byte-for-byte unchanged and does not hold generation" do
    Dir.mktmpdir do |dir|
      with_tv_journal(dir) do |journal,path|
        provider=Object.new
        provider.define_singleton_method(:television_research_ready_countries) { |_| nil.fetch("malformed") }
        bridge=BridgeServer.new(path:File.join(dir,"test.sock"),provider:provider,journal:journal)
        request=TelevisionResearchProtocol.status_request(countries:["AR"])
        original=File.binread(path)
        assert_equal "unavailable",bridge_packet(bridge,request)["error"]
        assert_equal original,File.binread(path)
        provider.define_singleton_method(:television_research_ready_countries) { |data| data.fetch("countries") }
        assert_equal ["AR"],bridge_packet(bridge,request).dig("result","ready_countries")
        assert_equal original,File.binread(path)
      end
    end
  end


  test "malformed account response through the actual AppServer readiness path cannot write a hold" do
    broken=TVResearchChannel.new(callbacks:[],selection:{})
    original_send=broken.method(:send_message)
    broken.define_singleton_method(:send_message) do |message|
      original_send.call(message)
      @messages.last["result"] = nil if message[:method]=="account/rateLimits/read"
    end
    ready=TVResearchChannel.new(callbacks:[],selection:{})
    channels=[broken,ready]
    Dir.mktmpdir do |dir|
      with_tv_journal(dir) do |journal,path|
        provider=AppServer.new(quota:quota,journal:journal,epoch_resolver:->(_){TV_EPOCH},
          television_research_enabled:true,television_research_countries:["AR"],channel_factory:-> {channels.shift})
        bridge=BridgeServer.new(path:File.join(dir,"test.sock"),provider:provider,journal:journal)
        request=TelevisionResearchProtocol.status_request(countries:["AR"])
        original=File.binread(path)
        packet=bridge_packet(bridge,request)
        refute_includes Array(packet.dig("result","ready_countries")),"AR"
        assert_equal original,File.binread(path)
        assert_equal ["AR"],bridge_packet(bridge,request).dig("result","ready_countries")
        assert_equal original,File.binread(path)
        refute (broken.requests+ready.requests).any? { |msg| %w[thread/start turn/start].include?(msg[:method]) }
      end
    end
  end

  def bridge_packet(bridge, envelope)
    left,right=UNIXSocket.pair
    left.write(JSON.generate(envelope)+"\n")
    bridge.handle(right)
    JSON.parse(left.gets)
  ensure
    left&.close
    right&.close
  end

  test "only a pre-write socket failure proves a request was not submitted" do
    Dir.mktmpdir do |dir|
      path=File.join(dir,"absent.sock")
      assert_raises(NotSubmitted){BridgeClient.new(path:path,timeout:1).generate({"fixture"=>1})}
      server=UNIXServer.new(path)
      reader=Thread.new do
        connection=server.accept
        connection.gets
      ensure
        connection&.close
      end
      error=assert_raises(Unavailable){BridgeClient.new(path:path,timeout:1).generate({"fixture"=>1})}
      refute error.is_a?(NotSubmitted)
    ensure
      reader&.join
      server&.close
    end
  end

  private

  def usage(counters, thread: "thread", turn: "turn")
    {"method"=>"thread/tokenUsage/updated", "params"=>{"threadId"=>thread,"turnId"=>turn,"tokenUsage"=>{"total"=>counters}}}
  end

  def callback(tool, args, id, thread: "thread", turn: "turn")
    { "method" => "item/tool/call", "id" => id, "params" => { "threadId" => thread, "turnId" => turn,
      "callId" => "call-#{id}", "tool" => tool, "arguments" => args } }
  end
  def selection = { "recommendations" => [{ "artist_id" => ARTIST, "evidence_refs" => %w[e1 e2] }] }
  def data = Contract.inventory(Contract.request(artist_id: SEED))
  def quota = IncludedQuota.new(account: "fake-account", verified: true)
  def provider(channel, sources)
    AppServer.new(quota: quota, research_enabled: true, research_pilot: [SEED],
      research_sources_factory: -> { sources }, channel_factory: -> { channel })
  end
end
