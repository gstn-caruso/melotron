require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/bridge_server")
require Rails.root.join("lib/melotron_codex_saga/app_server")
require "tmpdir"

class CatalogSectionDesignTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  Contract = MelotronCodexSaga::SectionProtocol
  Unavailable = MelotronCodexSaga::Unavailable

  class FakeModel
    attr_reader :calls
    attr_accessor :fail, :during_call
    def initialize
      @calls = []
    end
    def enabled? = true
    def generate(data)
      @calls << data
      raise Unavailable if fail

      during_call&.call
      shelf = data.fetch("shelves").first
      { "sections" => [{ "key" => shelf.fetch("key"), "variant" => "compact",
        "entries" => shelf.fetch("entries").map { |entry| entry.fetch("ref") }.reverse.first(12) }] }
    end
  end

  class FakeChannel
    attr_reader :requests, :closed
    def initialize(result:, wrong_model: false, secondary: { "usedPercent" => 15 })
      @result, @wrong_model, @secondary = result, wrong_model, secondary
      @requests = []
      @messages = []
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
          "model" => (@wrong_model ? "gpt-6-luna" : message.fetch(:params).fetch(:model)), "modelProvider" => "openai", "approvalPolicy" => "never",
          "sandbox" => { "type" => "readOnly", "networkAccess" => false }, "environments" => [] }
      when "turn/start"
        { "turn" => { "id" => "fake-turn" } }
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

  setup do
    @root = Dir.mktmpdir("section-design")
    @environment = %w[MELOTRON_MEDIA_SOURCE MELOTRON_SECTION_DESIGN_ENABLED MELOTRON_SECTION_DESIGN_SOCKET MELOTRON_SECTION_DESIGN_SURFACES MELOTRON_SECTION_DESIGN_LOCALE MELOTRON_SAGA_CODEX_SOCKET].to_h { |key| [key, ENV[key]] }
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    ENV["MELOTRON_SECTION_DESIGN_ENABLED"] = "1"
    ENV["MELOTRON_SECTION_DESIGN_SOCKET"] = "/tmp/synthetic-section.sock"
    ENV["MELOTRON_SECTION_DESIGN_SURFACES"] = "home,movies"
    ENV["MELOTRON_SECTION_DESIGN_LOCALE"] = "es"
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = ""
    @source = MediaSource.new
    3.times { |index| movie(index) }
  end

  teardown do
    @environment.each { |key, value| ENV[key] = value }
    FileUtils.rm_rf(@root)
  end

  test "monthly designs are independent, deduplicated and read-only on GET-equivalent lookup" do
    travel_to Time.zone.local(2026, 12, 15, 12) do
      assert_enqueued_jobs 2, only: GenerateCatalogSectionPlanJob do
        RequestCatalogSectionDesignsJob.perform_now
      end
      assert_equal %w[home movies], CatalogSectionPlan.where(source_key: @source.key).pluck(:surface).sort
      assert_no_enqueued_jobs { RequestCatalogSectionDesignsJob.perform_now }
      plan = CatalogSectionPlan.find_by!(source_key: @source.key, surface: "home")
      fake = FakeModel.new
      CatalogSectionGeneration.new(plan, model: fake).generate(plan.request_token)
      assert_equal "completed", plan.reload.state
      assert_equal Contract::MODEL, plan.published_model
      assert_equal Contract::VERSION, plan.published_version
      assert_equal 1, fake.calls.size
      published = plan.published_payload
      assert_no_difference("CatalogSectionPlan.count") do
        assert_no_enqueued_jobs do
          assert_equal published, CatalogSectionPlan.published_for(source_key: @source.key, surface: "home", locale: :es)
          assert_nil CatalogSectionPlan.published_for(source_key: "unrelated", surface: "home", locale: :es)
        end
      end
      travel_to Time.zone.local(2027, 1, 1, 12)
      assert_enqueued_jobs 2, only: GenerateCatalogSectionPlanJob do
        RequestCatalogSectionDesignsJob.perform_now
      end
      latest = CatalogSectionPlan.find_by!(source_key: @source.key, surface: "home", period: Date.new(2027, 1, 1))
      fake.fail = true
      CatalogSectionGeneration.new(latest, model: fake).generate(latest.request_token)
      assert_equal "failed", latest.reload.state
      assert_equal published, CatalogSectionPlan.published_for(source_key: @source.key, surface: "home", locale: :es)
      assert_no_enqueued_jobs { RequestCatalogSectionDesignsJob.perform_now }
    end
  end

  test "relevant changes request just the affected design and superseded tokens cannot publish" do
    RequestCatalogSectionDesignsJob.perform_now
    home = CatalogSectionPlan.find_by!(source_key: @source.key, surface: "home")
    movies = CatalogSectionPlan.find_by!(source_key: @source.key, surface: "movies")
    token = home.request_token
    original_movies = movies.request_token
    fake = FakeModel.new
    fake.during_call = -> { movie(4); RequestCatalogSectionDesignsJob.perform_now(@source.key, ["home"]) }
    CatalogSectionGeneration.new(home, model: fake).generate(token)
    assert_equal "pending", home.reload.state
    refute_equal token, home.request_token
    assert_empty home.published_payload
    assert_equal original_movies, movies.reload.request_token
    CatalogSectionGeneration.new(home, model: fake).generate(token)
    assert_equal 1, fake.calls.size
    fake.during_call = nil
    CatalogSectionGeneration.new(home, model: fake).generate(home.request_token)
    assert_equal "completed", home.reload.state
    assert_equal 2, fake.calls.size
  end

  test "jobs default off and never accept more than two surfaces during the pilot" do
    ENV["MELOTRON_SECTION_DESIGN_ENABLED"] = nil
    assert_no_difference("CatalogSectionPlan.count") { assert_no_enqueued_jobs { RequestCatalogSectionDesignsJob.perform_now } }
    ENV["MELOTRON_SECTION_DESIGN_ENABLED"] = "1"
    ENV["MELOTRON_SECTION_DESIGN_SURFACES"] = "home,movies,series"
    assert_empty CatalogSectionDesignPolicy.enabled_surfaces
    assert_no_difference("CatalogSectionPlan.count") { RequestCatalogSectionDesignsJob.perform_now }
  end

  test "synthetic index publishes a debounced event only for a new work, not repeated scans or track additions to an existing album" do
    add = lambda do |relative|
      path = Pathname(@root).join(relative)
      path.dirname.mkpath
      path.write("synthetic")
    end
    add.call("Películas/New/Film.mp4")
    assert_enqueued_jobs 1, only: RequestCatalogSectionDesignsJob do
      LibraryScan.new(@source).call
    end
    assert_no_enqueued_jobs(only: RequestCatalogSectionDesignsJob) { LibraryScan.new(@source).call }
    add.call("Música/Artist/Album/01.mp3")
    assert_enqueued_jobs 1, only: RequestCatalogSectionDesignsJob do
      LibraryScan.new(@source).call
    end
    add.call("Música/Artist/Album/02.mp3")
    assert_no_enqueued_jobs(only: RequestCatalogSectionDesignsJob) { LibraryScan.new(@source).call }
  end

  test "two profiles share the same inventory and plan regardless of play history, private playlists or favorites" do
    period = Date.current.beginning_of_month
    reference = MediaItem.in_source(@source).first
    album = MediaCollection.create!(source_key: @source.key, kind: "album", relative_path: "Música/Artist/Album", category: "Música",
      title: "Public album", artist: "Public artist", search_text: "public album", scan_token: "fixture")
    track = MediaItem.create!(source_key: @source.key, kind: "track", relative_path: "Música/Artist/Album/01.mp3", category: "Música",
      title: "Public track", artist: "Public artist", search_text: "public track", scan_token: "fixture", byte_size: 1,
      file_modified_at: Time.current, media_collection: album)
    home_before = CatalogSectionInventory.new(source_key: @source.key, surface: "home", locale: :es, period: period)
    music_before = CatalogSectionInventory.new(source_key: @source.key, surface: "music", locale: :es, period: period)
    first = Profile.create!(name: "Private fixture A")
    second = Profile.create!(name: "Private fixture B")
    first.media_activities.create!(media_item: reference, position: 123, rating: 4.5, played_at: Time.current, favorite: true)
    second.media_activities.create!(media_item: reference, position: 456, rating: 2.0, played_at: Time.current)
    first.music_playlists.create!(source_key: @source.key, title: "Secret playlist A").append_tracks([track])
    second.music_playlists.create!(source_key: @source.key, title: "Secret playlist B").append_tracks([track])
    first.media_activities.create!(media_item: track, position: 45, played_at: Time.current)
    home_after = CatalogSectionInventory.new(source_key: @source.key, surface: "home", locale: :es, period: period)
    music_after = CatalogSectionInventory.new(source_key: @source.key, surface: "music", locale: :es, period: period)
    assert_equal home_before.signature, home_after.signature
    refute music_before.empty?
    assert_equal music_before.signature, music_after.signature
    assert_equal music_before.data, music_after.data
    refute_includes Contract.request(music_after.data).to_json, "Secret playlist"
    serialized = Contract.request(home_after.data).to_json
    %w[profile position rating favorite activities playlist progress].each { |field| refute_includes serialized, field }
    refute_includes serialized, "Private fixture"
    refute_includes serialized, "Secret playlist"
    RequestCatalogSectionDesignsJob.perform_now
    home = CatalogSectionPlan.find_by!(source_key: @source.key, surface: "home")
    fake = FakeModel.new
    CatalogSectionGeneration.new(home, model: fake).generate(home.request_token)
    assert_equal home_before.data, fake.calls.sole
    assert_no_difference("CatalogSectionPlan.count") { RequestCatalogSectionDesignsJob.perform_now }
  end

  test "multiple event checks share one requested fingerprint for each affected surface" do
    RequestCatalogSectionDesignsJob.perform_now
    movie(7)
    movie(8)
    assert_enqueued_jobs 2, only: GenerateCatalogSectionPlanJob do
      RequestCatalogSectionDesignsJob.perform_now(@source.key, %w[home movies])
      RequestCatalogSectionDesignsJob.perform_now(@source.key, %w[home movies])
    end
    assert_equal 2, CatalogSectionPlan.where(source_key: @source.key).count
    assert CatalogSectionPlan.where(source_key: @source.key).all? { |plan| plan.enqueue_attempts == 1 }
  end

  class UnavailableEventQueue
    def enqueue(_job) = raise(SolidQueue::Job::EnqueueError, "synthetic event failure")
    def enqueue_at(_job, _timestamp) = raise(SolidQueue::Job::EnqueueError, "synthetic event failure")
  end

  test "daily fingerprint check repairs a lost index event without retrying identical requests" do
    add = lambda do |relative|
      path = Pathname(@root).join(relative)
      path.dirname.mkpath
      path.write("synthetic")
    end
    add.call("Movies/Initial/Film.mp4")
    LibraryScan.new(@source).call
    RequestCatalogSectionDesignsJob.perform_now
    home = CatalogSectionPlan.find_by!(source_key: @source.key, surface: "home")
    token = home.request_token
    adapter = RequestCatalogSectionDesignsJob.queue_adapter
    RequestCatalogSectionDesignsJob.queue_adapter = UnavailableEventQueue.new
    add.call("Movies/New/Another.mp4")
    LibraryScan.new(@source).call
    assert_equal token, home.reload.request_token
    RequestCatalogSectionDesignsJob.queue_adapter = adapter
    assert_enqueued_jobs 2, only: GenerateCatalogSectionPlanJob do
      RequestCatalogSectionDesignsJob.perform_now
    end
    refute_equal token, home.reload.request_token
    assert_no_enqueued_jobs { RequestCatalogSectionDesignsJob.perform_now }
  ensure
    RequestCatalogSectionDesignsJob.queue_adapter = adapter if adapter
  end

  test "publication rechecks the fingerprint at the transaction boundary after out-of-lock reads" do
    RequestCatalogSectionDesignsJob.perform_now
    home = CatalogSectionPlan.find_by!(source_key: @source.key, surface: "home")
    token = home.request_token
    original = home.method(:with_lock)
    locks = 0
    mutate = -> { movie(9) }
    home.define_singleton_method(:with_lock) do |*args, **kwargs, &block|
      locks += 1
      mutate.call if locks == 2
      original.call(*args, **kwargs, &block)
    end
    CatalogSectionGeneration.new(home, model: FakeModel.new).generate(token)
    assert_equal "failed", home.reload.state
    assert_equal "stale", home.failure
    assert_empty home.published_payload
  end

  test "published lookup ignores other model, version, malformed payload and source or locale" do
    valid = { "sections" => [{ "key" => "home:movies", "variant" => "standard", "entries" => ["item:1"] }] }
    attributes = { source_key: @source.key, surface: "home", locale: "es", generated_at: Time.current,
      state: "completed", published_model: Contract::MODEL, published_version: Contract::VERSION, published_payload: valid }
    CatalogSectionPlan.create!(attributes.merge(period: Date.new(2026, 8, 1)))
    CatalogSectionPlan.create!(attributes.merge(period: Date.new(2026, 9, 1), published_model: "gpt-6-luna"))
    CatalogSectionPlan.create!(attributes.merge(period: Date.new(2026, 10, 1), published_version: 99))
    CatalogSectionPlan.create!(attributes.merge(period: Date.new(2026, 11, 1), published_payload: { "sections" => [valid.fetch("sections").first.merge("variant" => "unsafe")] }))
    assert_equal valid, CatalogSectionPlan.published_for(source_key: @source.key, surface: "home", locale: "es")
    assert_nil CatalogSectionPlan.published_for(source_key: @source.key, surface: "home", locale: "en")
    refute CatalogSectionPlan.new(attributes.merge(period: Date.new(2026, 12, 1), locale: "other")).valid?
  end

  test "host allowlist rejects nonpilot surfaces before consuming shared saga attempt capacity" do
    result = { "sections" => [{ "key" => "home:movies", "variant" => "standard", "entries" => ["item:1"] }] }
    quota = MelotronCodexSaga::IncludedQuota.new(account: "fictional", verified: true)
    channel = FakeChannel.new(result: result)
    provider = MelotronCodexSaga::AppServer.new(quota: quota, section_enabled: true, section_surfaces: %w[home movies], channel_factory: -> { channel })
    assert_raises(Unavailable) { provider.generate_section(sample_inventory.merge("surface" => "series")) }
    assert_empty channel.requests
    assert_raises(Unavailable) do
      MelotronCodexSaga::AppServer.new(quota: quota, section_enabled: true, section_surfaces: %w[home movies series], channel_factory: -> { channel }).generate_section(sample_inventory)
    end
    assert_empty channel.requests
    fake = Object.new
    calls = []
    fake.define_singleton_method(:section_allowed?) { |_surface| false }
    fake.define_singleton_method(:generate_section) { |_data| raise "must not dispatch" }
    fake.define_singleton_method(:generate) do |data|
      calls << data
      { "summary" => "Test", "cover" => nil, "works" => data.fetch("works").map { |work| work.slice("ref", "role") } }
    end
    bridge = MelotronCodexSaga::BridgeServer.new(path: "/unused", provider: fake)
    21.times do
      assert_equal({ "error" => "unavailable" }, bridge_request(bridge, Contract.request(sample_inventory)))
    end
    saga_data = { "title" => "Saga", "episodes_by_season" => {}, "extra_count" => 0, "cover_candidates" => [],
      "works" => [{ "ref" => "item:1", "role" => "movie", "evidence" => "manual", "title" => "Film" }] }
    reply = bridge_request(bridge, { "version" => 1, "kind" => "saga_editorial", "inventory" => saga_data })
    assert_equal "Test", reply.dig("result", "summary")
    assert_equal 1, calls.size
  end

  test "bridge rejects arbitrary keys, cross-shelf refs, duplicate refs across shelves and unapproved variants" do
    data = sample_inventory
    valid = { "sections" => [{ "key" => "home:movies", "variant" => "compact", "entries" => ["item:1"] }] }
    assert_equal data, Contract.inventory(Contract.request(data))
    assert_equal valid, Contract.validate_result(data, valid)
    forged = [
      { "sections" => [valid["sections"].first.merge("html" => "<script>")] },
      { "sections" => [valid["sections"].first.merge("entries" => ["item:2"])] },
      { "sections" => [valid["sections"].first.merge("variant" => "url(x)")] },
      { "sections" => valid["sections"] + [{ "key" => "home:other", "variant" => "standard", "entries" => ["item:1"] }] }
    ]
    forged.each { |result| assert_raises(Unavailable) { Contract.validate_result(data, result) } }
    assert_raises(Unavailable) { Contract.request(data.merge("profile" => "secret")) }
    assert_raises(Unavailable) { Contract.request(data.merge("shelves" => [data.fetch("shelves").first.merge("entries" => [data.fetch("shelves").first.fetch("entries").first] * 2)])) }
    transport = Object.new
    calls = []
    transport.define_singleton_method(:generate) { |request| calls << request; valid }
    assert_equal valid, CatalogSectionDesignModel.new(path: "/fake.sock", transport: transport).generate(data)
    assert_equal "section_design", calls.sole.fetch("kind")
    refute calls.sole.key?("model")
  end

  test "Astra is fixed at host, schema and quota checks precede inference; no model substitution" do
    data = sample_inventory
    result = { "sections" => [{ "key" => "home:movies", "variant" => "standard", "entries" => ["item:1"] }] }
    quota = MelotronCodexSaga::IncludedQuota.new(account: "fictional", verified: true)
    channel = FakeChannel.new(result: result)
    assert_raises(Unavailable) do
      MelotronCodexSaga::AppServer.new(quota: quota, channel_factory: -> { raise "real provider must not open" }).generate_section(data)
    end
    provider = MelotronCodexSaga::AppServer.new(quota: quota, section_enabled: true, section_surfaces: %w[home movies], channel_factory: -> { channel })
    assert_equal result, provider.generate_section(data)
    thread = channel.requests.find { |request| request[:method] == "thread/start" }.fetch(:params)
    assert_equal Contract::MODEL, thread.fetch(:model)
    assert_equal false, thread.fetch(:allowProviderModelFallback)
    assert_empty thread.fetch(:dynamicTools)
    turn = channel.requests.find { |request| request[:method] == "turn/start" }.fetch(:params)
    assert_equal Contract::SCHEMA, turn.fetch(:outputSchema)
    assert_equal "default", turn.fetch(:serviceTier)
    [FakeChannel.new(result: result, wrong_model: true), FakeChannel.new(result: result, secondary: nil)].each do |blocked|
      assert_raises(Unavailable) { MelotronCodexSaga::AppServer.new(quota: quota, section_enabled: true, section_surfaces: %w[home movies], channel_factory: -> { blocked }).generate_section(data) }
      assert_not blocked.requests.any? { |request| request[:method] == "turn/start" }
    end
    bridge_channel = FakeChannel.new(result: result)
    bridge_provider = MelotronCodexSaga::AppServer.new(quota: quota, section_enabled: true, section_surfaces: %w[home movies], channel_factory: -> { bridge_channel })
    server = MelotronCodexSaga::BridgeServer.new(path: "/unused", provider: bridge_provider)
    left, right = UNIXSocket.pair
    left.write(JSON.generate(Contract.request(data)) + "\n")
    server.handle(right)
    assert_equal({ "result" => result }, MelotronCodexSaga::Protocol.read_line(left, 4096))
    assert_equal Contract::MODEL, bridge_channel.requests.find { |message| message[:method] == "thread/start" }.fetch(:params).fetch(:model)
    left.close
    right.close
    left, right = UNIXSocket.pair
    left.write(JSON.generate(Contract.request(data).merge("model" => "untrusted")) + "\n")
    server.handle(right)
    assert_equal({ "error" => "unavailable" }, MelotronCodexSaga::Protocol.read_line(left, 1024))
    assert_equal 1, bridge_channel.requests.count { |request| request[:method] == "turn/start" }
  ensure
    left&.close
    right&.close
  end

  private

  def bridge_request(server, request)
    left, right = UNIXSocket.pair
    left.write(JSON.generate(request) + "\n")
    server.handle(right)
    MelotronCodexSaga::Protocol.read_line(left, 4096)
  ensure
    left&.close
    right&.close
  end

  def movie(index)
    MediaItem.create!(source_key: @source.key, kind: "movie", relative_path: "Movies/#{index}.mp4", category: "Movies", title: "Film #{index}",
      search_text: "film", scan_token: "fixture", byte_size: 1, file_modified_at: Time.current + index.seconds)
  end

  def sample_inventory
    { "surface" => "home", "period" => "2026-12-01", "shelves" => [
      { "key" => "home:movies", "title" => "Movies", "entries" => [{ "ref" => "item:1", "title" => "One", "year" => 2000 }] },
      { "key" => "home:other", "title" => "Other", "entries" => [{ "ref" => "item:1", "title" => "One", "year" => 2000 }, { "ref" => "item:2", "title" => "Two", "year" => nil }] }
    ] }
  end
end
