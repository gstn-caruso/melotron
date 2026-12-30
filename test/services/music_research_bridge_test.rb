require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/app_server")

class MusicResearchBridgeTest < ActiveSupport::TestCase
  include MelotronCodexSaga
  SEED = "11111111-aaaa-aaaa-aaaa-111111111111"
  ARTIST = "22222222-aaaa-aaaa-aaaa-222222222222"
  TRACK = "33333333-aaaa-aaaa-aaaa-333333333333"
  Contract = MusicResearchProtocol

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
    def initialize(callbacks:, selection:, secondary: { "usedPercent" => 20 })
      @callbacks, @selection, @secondary = callbacks, selection, secondary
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
      end
    end
    def receive = @messages.shift || raise(Unavailable)
    def close = nil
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

  test "invalid model evidence cannot be published even after valid public research" do
    sources = Sources.new
    invalid = { "recommendations" => [{ "artist_id" => ARTIST, "evidence_refs" => ["forged"] }] }
    channel = Channel.new(callbacks: [callback("similar_artists", {}, 10)], selection: invalid)
    assert_raises(Unavailable) { provider(channel, sources).generate_research(data) }
    assert_equal [[:artist, SEED], [:similar, SEED]], sources.calls
  end

  private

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
