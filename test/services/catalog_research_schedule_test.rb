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

  test "recurrence uses supported 20 second Cron interval" do
    config = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml"))
    schedule = Fugit.parse(config.fetch("production").fetch("research_catalog_entity").fetch("schedule"))
    assert_instance_of Fugit::Cron, schedule
    first = schedule.next_time(@now)
    assert_equal 20, schedule.next_time(first).to_i - first.to_i
    ENV["MELOTRON_ENTITY_RESEARCH_ENABLED"] = "0"
    config = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml"))
    refute config.fetch("production").key?("research_catalog_entity")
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

  private

  def scheduler(fail: false)
    CatalogResearchSchedule.new(source: MediaSource.new, inventory: Inventory.new(@seeds),
      model_factory: ->(seed) { Model.new(seed, @calls, fail) }, sleeper: ->(_seconds) {})
  end
end
