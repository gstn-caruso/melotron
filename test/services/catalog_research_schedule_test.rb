require "test_helper"
require "fugit"

class CatalogResearchScheduleTest < ActiveSupport::TestCase
  include MelotronCodexSaga
  Seed = CatalogResearchSeed::Seed
  Inventory = Struct.new(:seeds)
  Model = Struct.new(:seed, :calls, :fail) do
    def enabled? = true
    def allows?(reference) = reference == seed.reference
    def generate(reference: nil, artist_id: nil)
      calls << (reference || artist_id)
      raise MelotronCodexSaga::Unavailable if fail
      {"seed_qid" => "Q1", "seed_title" => "Public seed", "recommendations" => []}
    end
  end

  setup do
    @names = %w[MELOTRON_ENTITY_RESEARCH_ENABLED MELOTRON_ENTITY_RESEARCH_SOCKET MELOTRON_ENTITY_RESEARCH_DAILY_LIMIT]
    @old = ENV.to_h.slice(*@names)
    ENV.update("MELOTRON_ENTITY_RESEARCH_ENABLED" => "1", "MELOTRON_ENTITY_RESEARCH_SOCKET" => "/nonexistent",
      "MELOTRON_ENTITY_RESEARCH_DAILY_LIMIT" => "2")
    @seeds = [Seed.new("episode", "tt1000003", "ep", nil), Seed.new("movie", "tt1000001", "movie", nil),
      Seed.new("series", "tt1000002", "series", nil)]
    @calls = []
    @now = Time.utc(2026, 12, 30, 10)
  end

  teardown do
    @names.each { |key| ENV[key] = @old[key] }
  end

  test "one verified work per tick in deterministic priority; daily cap and TTL persist" do
    schedule = scheduler
    assert schedule.tick(now: @now)
    assert_equal ["movie:tt1000001"], @calls
    assert schedule.tick(now: @now + 30.seconds)
    assert_nil schedule.tick(now: @now + 60.seconds)
    assert_equal ["movie:tt1000001", "series:tt1000002"], @calls
    assert scheduler.tick(now: @now + 1.day)
    assert_equal "episode:tt1000003", @calls.last
    assert_nil scheduler.tick(now: @now + 2.days)
    assert scheduler.tick(now: @now + 31.days)
    assert_equal "movie:tt1000001", @calls.last
    assert_equal 3, PublicWorkResearch.count
  end

  test "disabled, shared provider lock busy, and failed uncertain result never fan out" do
    ENV["MELOTRON_ENTITY_RESEARCH_ENABLED"] = "0"
    assert_nil scheduler.tick(now: @now)
    assert_empty @calls
    ENV["MELOTRON_ENTITY_RESEARCH_ENABLED"] = "1"
    CatalogProviderLookupLock.synchronize do
      assert_nil scheduler.tick(now: @now)
    end
    assert_empty @calls
    refute scheduler(fail: true).tick(now: @now)
    assert_equal ["movie:tt1000001"], @calls
    assert_equal "failed", PublicWorkResearch.sole.state
    assert_nil scheduler.tick(now: @now + 31.days)
    assert_equal 1, @calls.size
  end

  test "failed director no-turn receipts and a disabled local pilot do not stop the existing scheduler" do
    ENV["MELOTRON_DIRECTOR_RELATIONS_ENABLED"] = nil
    DirectorRelationPlan.create!(source_key: MediaSource.new.key, provider: "wikidata", person_id: "Q100",
      state: "failed", blocking_failure: false)
    seed = Seed.new("director", "Q100", "director", nil)
    no_turn = Model.new(seed, [], false)
    no_turn.define_singleton_method(:generate) do |**|
      raise EntityResearchFailure.new({ "turn_started" => false, "tokens" => nil }, uncertain: false)
    end
    refute PublicWorkResearch.refresh(kind: "director", seed_id: "Q100", model: no_turn, signature: "entity:director")
    refute PublicWorkResearch.find_by(seed_kind: "director").blocking_failure?
    assert scheduler.tick(now: @now)
    assert_equal ["movie:tt1000001"], @calls
    DirectorRelationPlan.sole.update!(blocking_failure: true)
    assert_nil scheduler.tick(now: @now + 1.day)
    assert_equal 1, @calls.size
    DirectorRelationPlan.sole.update!(blocking_failure: false)
    row = PublicWorkResearch.find_by(seed_kind: "director")
    row.update!(state: "idle")
    no_turn.define_singleton_method(:generate) do |**|
      raise EntityResearchFailure.new({ "turn_started" => true, "tokens" => nil }, uncertain: true)
    end
    refute PublicWorkResearch.refresh(kind: "director", seed_id: "Q100", model: no_turn, signature: "entity:changed")
    assert row.reload.blocking_failure?
    assert_nil scheduler.tick(now: @now + 1.day)
    assert_equal 1, @calls.size
  ensure
    ENV["MELOTRON_DIRECTOR_RELATIONS_ENABLED"] = nil
  end

  test "one minute heartbeat and dedicated pool are configured only while enabled" do
    config = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml"))
    schedule = Fugit.parse(config.fetch("production").fetch("research_catalog_entity").fetch("schedule"))
    assert_instance_of Fugit::Cron, schedule
    first = schedule.next_time(@now)
    assert_equal 60, schedule.next_time(first).to_i - first.to_i
    queue = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/queue.yml")).fetch("production").fetch("workers")
    assert_equal ["default","solid_queue_recurring","mailers"], queue.first.fetch("queues")
    assert_equal "catalog_research", queue.last.fetch("queues")
    assert_equal 1, queue.last.fetch("threads")
    assert_equal "catalog_research", ResearchCatalogEntityJob.queue_name
    ENV["MELOTRON_ENTITY_RESEARCH_ENABLED"] = "0"
    config = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml"))
    refute config.fetch("production").key?("research_catalog_entity")
    assert_equal "*", ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/queue.yml")).fetch("production").fetch("workers").sole.fetch("queues")
  end

  test "shared cooldown is consulted and remembered without overwriting other provider or cursor" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "state.json")
      File.write(path, {"wikidata"=>@now.to_i + 3600, "musicbrainz"=>@now.to_i + 7200, "next_kind"=>"episode"}.to_json)
      cooldowns = CatalogResearchCooldowns.new(MediaSource.new, path: path)
      refute cooldowns.permits?(@seeds[1], now: @now)
      assert cooldowns.permits?(@seeds[1], now: @now + 3601)
      cooldowns.remember(ProviderCooldown.new("wikidata", 7200), now: @now)
      data = JSON.parse(File.read(path))
      assert_equal @now.to_i + 7200, data["wikidata"]
      assert_equal @now.to_i + 7200, data["musicbrainz"]
      assert_equal "episode", data["next_kind"]
    end
  end

  test "durable hourly cap stops before seed selection and expires without bypassing host ceiling" do
    ENV["MELOTRON_ENTITY_RESEARCH_DAILY_LIMIT"] = "120"
    previous = PublicWorkResearch.create!(seed_kind:"movie", seed_id:"tt9999999", state:"completed", attempted_at:@now-10.minutes, input_signature:"entity:prior")
    19.times do |index|
      previous.attempts.create!(started_at:@now-10.minutes, finished_at:@now-9.minutes,
        state:"completed", request_token:"attempt-#{index}")
    end
    previous.attempts.create!(started_at:@now-61.minutes,finished_at:@now-59.minutes,state:"completed",request_token:"boundary")
    schedule = scheduler
    assert_nil schedule.tick(now:@now)
    assert_equal :budget, schedule.last_outcome
    assert_empty @calls
    assert schedule.tick(now:@now+1.hour)
    assert_equal ["movie:tt1000001"], @calls
  end

  test "all provider cooldowns suppress calls and do not spin" do
    cooldowns = Object.new
    cooldowns.define_singleton_method(:permits?) { |*, **| false }
    schedule = scheduler(cooldowns: cooldowns)
    assert_nil schedule.tick(now:@now)
    assert_equal :idle, schedule.last_outcome
    assert_empty @calls
    assert_equal 0, PublicWorkResearch.count
  end

  test "only exact explicitly reviewed deterministic transport failure can be retried once; previous telemetry and status retained" do
    seed = @seeds.find { |value| value.kind == "movie" }
    dossier = PublicWorkResearch.create!(seed_kind: seed.kind, seed_id: seed.id, state:"failed",
      attempted_at:@now-5.minutes, input_signature:"entity:old")
    before = dossier.attempts.create!(request_token:"known", state:"failed", started_at:@now-5.minutes,
      finished_at:@now-4.minutes, turn_started:true,
      tokens:{"inputTokens"=>654,"cachedInputTokens"=>0,"outputTokens"=>19,"reasoningOutputTokens"=>0,"totalTokens"=>673})
    calls = []
    model = Model.new(seed, calls, false)
    model.define_singleton_method(:attempt_metrics) { {"turn_started"=>true,"tokens"=>nil} }
    schedule = CatalogResearchSchedule.new(source:MediaSource.new, inventory:Inventory.new(@seeds),model_factory:->(_){model},sleeper:->(_){})
    args = {kind:seed.kind, seed_id:seed.id, attempt_id:before.id, expected_total_tokens:673, diagnostic:"invalid_bindings", now:@now}
    assert_nil schedule.tick(now:@now)
    assert_nil schedule.retry_reviewed_transport(**args.merge(expected_total_tokens:672))
    assert_nil schedule.retry_reviewed_transport(**args.merge(diagnostic:"timeout"))
    assert_nil schedule.retry_reviewed_transport(**args.merge(attempt_id:before.id+1))
    assert_empty calls
    assert_nil before.reload.reviewed_at
    assert schedule.retry_reviewed_transport(**args)
    assert_equal ["movie:#{seed.id}"], calls
    assert_equal "completed", dossier.reload.state
    assert_equal "failed",before.reload.state
    assert_equal 673,before.tokens.fetch("totalTokens")
    assert_equal "invalid_bindings:net_http_response_return",before.reviewed_failure_code
    assert_equal @now,before.reviewed_at
    assert_equal 2,dossier.attempts.count
    assert_nil schedule.retry_reviewed_transport(**args)
    assert_equal 1,calls.size
  end

  test "uncertain attempt without official receipt cannot be acknowledged as the known transport failure" do
    seed = @seeds.find { |value| value.kind == "movie" }
    row = PublicWorkResearch.create!(seed_kind:seed.kind, seed_id:seed.id, state:"failed", attempted_at:@now-1.minute,
      input_signature:"entity:unknown")
    attempt = row.attempts.create!(request_token:"unknown",state:"failed",started_at:@now-1.minute,finished_at:@now,turn_started:nil,tokens:nil)
    assert_nil scheduler.retry_reviewed_transport(kind:seed.kind,seed_id:seed.id,attempt_id:attempt.id,
      expected_total_tokens:673,diagnostic:"invalid_bindings",now:@now)
    assert_empty @calls
    assert_nil attempt.reload.reviewed_at
  end

  test "catalog reserves at most the last daily slot only for an actually ready automatic TV opportunity" do
    television = Object.new
    due = true
    enqueue = []
    television.define_singleton_method(:automatic_due?) { |now:| due }
    schedule = CatalogResearchSchedule.new(source:MediaSource.new,inventory:Inventory.new(@seeds),
      model_factory:->(seed){Model.new(seed,@calls,false)},sleeper:->(_){},television_schedule:-> { television },television_enqueue:-> { enqueue << :tv })
    assert schedule.tick(now:@now)
    assert_nil schedule.tick(now:@now+1.minute)
    assert_equal :budget, schedule.last_outcome
    assert_equal 1, @calls.size
    assert_equal [:tv], enqueue
    # A disabled, waiting or unavailable television job cannot reserve a slot.
    due = false
    assert schedule.tick(now:@now+2.minutes)
    assert_equal 2, @calls.size
    assert_nil schedule.tick(now:@now+3.minutes)
  end

  private

  def scheduler(fail: false, cooldowns: CatalogResearchCooldowns.new(MediaSource.new))
    CatalogResearchSchedule.new(source: MediaSource.new, inventory: Inventory.new(@seeds),
      model_factory: ->(seed) { Model.new(seed, @calls, fail) }, cooldowns: cooldowns, sleeper: ->(_seconds) {})
  end
end
