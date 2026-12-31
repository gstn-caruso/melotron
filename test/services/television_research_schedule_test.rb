require "test_helper"

class TelevisionResearchScheduleTest < ActiveSupport::TestCase
  include MelotronCodexSaga
  NOW = Time.utc(2026,12,30,10)
  CANDIDATE = {"country"=>"AR", "qid"=>"Q123", "name"=>"Fixture TV", "official_url"=>"https://fixture.example/tv",
    "provider"=>"youtube_video", "provider_id"=>"abcdefghijk", "source_url"=>"https://www.wikidata.org/wiki/Q123"}.freeze

  class Model
    attr_reader :calls, :attempt_metrics
    def initialize(result:, countries: %w[AR VE], failure: nil)
      @calls, @result, @countries, @failure = [], result, countries, failure
    end
    attr_reader :countries
    def enabled? = true
    def allows?(country) = countries.include?(country)
    def generate(country:)
      @calls << country
      raise @failure if @failure
      @attempt_metrics = {"turn_started"=>true,"tokens"=>nil}
      {"candidates"=>@result}
    end
  end

  def scheduler(model)
    TelevisionResearchSchedule.new(model: model)
  end

  test "one country per day, pending review only, duplicate and administrator decisions are preserved" do
    model = Model.new(result:[CANDIDATE])
    assert scheduler(model).tick(country:"AR", now:NOW)
    assert_equal ["AR"], model.calls
    candidate = TelevisionChannelCandidate.sole
    assert_equal "pending", candidate.state
    assert_equal false, candidate.review_attributes.fetch("authorized")
    assert_equal false, candidate.review_attributes.fetch("enabled")
    refute TelevisionChannel.exists?(official_url:CANDIDATE.fetch("official_url"))
    candidate.update!(state:"dismissed")
    refute scheduler(model).tick(country:"AR", now:NOW+1.hour)
    assert scheduler(model).tick(country:"AR", now:NOW+8.days)
    assert_equal [candidate.id], TelevisionChannelCandidate.pluck(:id)
    assert_equal "dismissed", candidate.reload.state
    channel = TelevisionChannel.create!(country:"AR",name:"Manual",official_url:"https://other.example",enabled:false)
    revised = CANDIDATE.merge("qid"=>"Q456", "source_url"=>"https://www.wikidata.org/wiki/Q456", "official_url"=>channel.official_url, "name"=>"From agent","provider_id"=>"zyxwvutsrqp")
    assert scheduler(Model.new(result:[revised])).tick(country:"AR", now:NOW+16.days)
    assert_equal "Manual", channel.reload.name
    refute channel.enabled?
    assert_equal 2, TelevisionChannelCandidate.count
  end

  test "shared admission honors existing catalog budget and TV attempts reciprocally block it" do
    old = ENV["MELOTRON_ENTITY_RESEARCH_DAILY_LIMIT"]
    ENV["MELOTRON_ENTITY_RESEARCH_DAILY_LIMIT"] = "1"
    model = Model.new(result:[])
    assert scheduler(model).tick(country:"AR",now:NOW)
    refute CatalogResearchAdmission.new.available?(now:NOW+1.hour)
    refute scheduler(model).tick(country:"VE",now:NOW+1.hour)
    refute CatalogResearchAdmission.new.blocked?
  ensure
    ENV["MELOTRON_ENTITY_RESEARCH_DAILY_LIMIT"] = old
  end

  test "an existing blocked public-work ledger prevents any television model turn" do
    PublicWorkResearch.create!(seed_kind:"movie",seed_id:"tt1234567",state:"failed",attempted_at:NOW-1.day,input_signature:"entity:fixture")
    model = Model.new(result:[CANDIDATE])
    refute scheduler(model).tick(country:"AR",now:NOW)
    assert_empty model.calls
    assert_empty TelevisionResearchAttempt.all
  end

  test "duplicate provider identities cannot manufacture additional pending records" do
    map = TelevisionMap.new
    first = TelevisionChannelCandidate.record!(CANDIDATE,map:map)
    second = TelevisionChannelCandidate.record!(CANDIDATE.merge("qid"=>"Q456","source_url"=>"https://www.wikidata.org/wiki/Q456"),map:map)
    assert_equal first.id, second.id
    assert_equal "Q123", second.qid
  end

  test "unknown outcome blocks both schedulers; malformed publication never partially persists" do
    model = Model.new(result:[CANDIDATE, CANDIDATE.merge("provider_id"=>"https://evil.example")])
    refute scheduler(model).tick(country:"AR",now:NOW)
    assert_empty TelevisionChannelCandidate.all
    refute CatalogResearchAdmission.new.blocked?
    failed = Model.new(result:[], failure: MelotronCodexSaga::Unavailable.new)
    refute scheduler(failed).tick(country:"VE",now:NOW+1.day)
    assert CatalogResearchAdmission.new.blocked?
    refute scheduler(model).tick(country:"AR",now:NOW+20.days)
    assert_equal ["AR"], model.calls
  end
end
