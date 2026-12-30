require "test_helper"

class CatalogLookupBudgetTest < ActiveSupport::TestCase
  class Client
    attr_reader :calls
    attr_accessor :error
    def initialize = @calls = []
    def get_image(url) = get(url)
    def get_unscaled_image(image) = get(image.url)
    def get(url, **)
      @calls << url
      raise error if error
      {}
    end
  end

  test "requests are sequential across hosts and total quota limits all adapters" do
    time = 0.0
    client = Client.new
    budget = CatalogLookupBudget.new(client: client, limits: { "wikidata" => 3, "wikipedia" => 3 }, total_limit: 2, seconds: 30,
      monotonic: -> { time }, sleeper: ->(delay) { time += delay })
    budget.get("https://query.wikidata.org/sparql")
    budget.get("https://en.wikipedia.org/w/api.php")
    assert_operator time, :>=, 1.1
    assert_raises(CatalogLookupBudget::Deferred) { budget.get("https://www.wikidata.org/w/api.php") }
    assert_equal 2, client.calls.size
    assert_raises(CatalogLookupBudget::Deferred) { budget.get("https://other.test/path") }
  end

  test "Retry After throttles just the provider without retrying or forgetting cooldown" do
    client = Client.new
    client.error = CatalogMetadataClient::Unavailable.new("limit", status: 429, retry_after: "172800")
    now = Time.current
    budget = CatalogLookupBudget.new(client: client, limits: { "wikidata" => 10, "musicbrainz" => 10 }, seconds: 30, clock: -> { now }, sleeper: ->(_) {})
    assert_raises(CatalogLookupBudget::Deferred) { budget.get("https://query.wikidata.org/sparql") }
    assert_equal now.to_i + 172800, budget.cooldowns.fetch("wikidata")
    assert_not budget.available?("wikidata")
    assert budget.available?("musicbrainz")
    assert_raises(CatalogLookupBudget::Deferred) { budget.get("https://www.wikidata.org/w/api.php") }
    assert_equal 1, client.calls.size
    next_budget = CatalogLookupBudget.new(client: client, limits: { "wikidata" => 10 }, seconds: 30, clock: -> { now + 1.day }, cooldowns: budget.cooldowns)
    assert_not next_budget.available?("wikidata")
  end
  test "Commons metadata and portrait share Wikidata pacing and its durable cooldown" do
    time = 0.0
    client = Client.new
    budget = CatalogLookupBudget.new(client: client, limits: { "wikidata" => 3 }, seconds: 30, monotonic: -> { time }, sleeper: ->(delay) { time += delay })
    budget.get("https://commons.wikimedia.org/w/api.php")
    assert_raises(CatalogLookupBudget::Deferred) { budget.get("https://thumb.wikimedia.org/wikipedia/commons/thumb/7/70/Example.png/500px-Example.png") }
    budget.get_image("https://thumb.wikimedia.org/wikipedia/commons/thumb/7/70/Example.png/500px-Example.png")
    assert_equal 2, budget.counts.fetch("wikidata")
    assert_operator time, :>=, 1.1
    client.error = CatalogMetadataClient::Unavailable.new("limit", status: 503, retry_after: "3600")
    assert_raises(CatalogLookupBudget::Deferred) { budget.get_image("https://thumb.wikimedia.org/wikipedia/commons/thumb/7/70/Example.png/500px-Example.png") }
    assert_not budget.available?("wikidata")
    assert_raises(CatalogLookupBudget::Deferred) { budget.get("https://www.wikidata.org/w/api.php") }
    assert_equal 3, client.calls.size
  end

  test "unscaled transfer has the same Wikidata quota and rejects unsupported descriptors before counting" do
    time = 0.0
    client = Client.new
    budget = CatalogLookupBudget.new(client: client, limits: { "wikidata" => 2 }, seconds: 30, monotonic: -> { time }, sleeper: ->(delay) { time += delay })
    clean = "https://upload.wikimedia.org/wikipedia/commons/7/70/Example.png"
    image = CommonsUnscaledImage.from_imageinfo({ "thumburl" => clean, "mime" => "image/png", "size" => 20, "width" => 1, "height" => 1 }, filename: "Example.png")
    assert_raises(CatalogLookupBudget::Deferred) { budget.get_image(clean) }
    assert_raises(CatalogLookupBudget::Deferred) { budget.get_unscaled_image(image.with(height: 4097)) }
    assert_empty budget.counts
    budget.get("https://commons.wikimedia.org/w/api.php")
    budget.get_unscaled_image(image)
    assert_equal 2, budget.counts.fetch("wikidata")
    assert_equal clean, client.calls.last
    assert_operator time, :>=, 1.1
    assert_raises(CatalogLookupBudget::Deferred) { budget.get_unscaled_image(image) }
  end

end
