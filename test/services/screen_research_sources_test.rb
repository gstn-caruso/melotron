require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/screen_research_protocol")

class ScreenResearchSourcesTest < ActiveSupport::TestCase
  include MelotronCodexSaga
  Fake = Struct.new(:responses, :queries) do
    def query(query)
      queries << query
      responses.shift
    end
  end

  test "exact seed resolution rejects duplicate or wrong class and free query arguments" do
    client = Fake.new([bindings({ "seed" => entity("Q1"), "seedLabel" => "Seed", "matchingType" => "yes" },
      { "seed" => entity("Q2"), "seedLabel" => "Other" })], [])
    source = ScreenResearchSources.new(client)
    assert_raises(Unavailable) { source.resolve("tt1000001", kind: "movie") }
    assert_raises(Unavailable) { source.resolve("tt1000001\" UNION", kind: "movie") }
    assert_raises(Unavailable) { source.discover("Q1", relation: "SERVICE <http://localhost>") }
    assert_equal 1, client.queries.size
  end

  test "typed exact public identities and documented relations support diverse results without retrieving content" do
    client = Fake.new([
      bindings({ "seed" => entity("Q1"), "seedLabel" => "Seed", "matchingType" => "yes" }),
      bindings({ "candidate" => entity("Q2"), "candidateLabel" => "Short", "class" => entity("Q24862"),
        "imdb" => "tt1000002", "year" => "2020", "value" => entity("Q99"), "valueLabel" => "Director" }),
      bindings({ "candidate" => entity("Q3"), "candidateLabel" => "Composer", "kind" => "artist", "relationship" => "composer",
        "externalId" => "11111111-aaaa-aaaa-aaaa-111111111111" }),
      bindings({ "candidate" => entity("Q4"), "candidateLabel" => "Analysis", "kind" => "web_video", "relationship" => "video_about",
        "externalId" => "abcdefghijk" })
    ], [])
    sources = ScreenResearchSources.new(client)
    assert_equal({ "qid" => "Q1", "name" => "Seed" }, sources.resolve("tt1000001", kind: "movie"))
    short = sources.discover("Q1", relation: "director").sole
    assert_equal ["short", "tt1000002", 2020], short.values_at("kind", "imdb_id", "year")
    assert_equal ["director", "Q99", "Director"], short.fetch("evidence").sole.values_at("relation", "value_id", "label")
    assert_equal "artist", sources.discover("Q1", relation: "music").sole.fetch("kind")
    assert_equal "web_video", sources.discover("Q1", relation: "video").sole.fetch("kind")
    assert_includes client.queries[1], "wdt:P57"
    assert_includes client.queries[2], "wdt:P86"
    assert_includes client.queries[3], "wdt:P31 wd:Q63412991"
    assert_includes client.queries[3], "wdt:P1651"
  end

  test "adaptation and collaborator lookup retain distinct documented credits, not arbitrary relation" do
    base = { "candidate" => entity("Q2"), "candidateLabel" => "Work", "class" => entity("Q11424"),
      "imdb" => "tt1000002", "year" => "2020", "value" => entity("Q99"), "valueLabel" => "Person or source" }
    client = Fake.new([bindings(base), bindings(base.merge("role" => "screenwriter")),
      bindings(base.merge("role" => "unsupported"))], [])
    source = ScreenResearchSources.new(client)
    assert_equal "adaptation", source.discover("Q1", relation: "adaptation").sole.fetch("evidence").sole.fetch("relation")
    assert_equal "screenwriter", source.discover("Q1", relation: "collaborator").sole.fetch("evidence").sole.fetch("relation")
    assert_empty source.discover("Q1", relation: "collaborator")
    assert_includes client.queries.first, "wdt:P144"
    assert_includes client.queries.second, "wdt:P58"
  end

  test "verified QID and IMDb are corroborated in the same guarded search, including zero candidates" do
    candidate = { "seedLabel" => "Seed", "candidate" => entity("Q2"), "candidateLabel" => "Work",
      "class" => entity("Q11424"), "imdb" => "tt1000002", "value" => entity("Q99"), "valueLabel" => "Director" }
    client = Fake.new([bindings(candidate), bindings({ "seedLabel" => "Seed" }), bindings], [])
    source = ScreenResearchSources.new(client)
    seed, rows = source.discover_verified("Q1", imdb: "tt1000001", kind: "movie", relation: "director")
    assert_equal({ "qid" => "Q1", "name" => "Seed" }, seed)
    assert_equal "tt1000002", rows.sole.fetch("imdb_id")
    assert_equal 1, client.queries.size
    assert_includes client.queries.first, 'wdt:P345 "tt1000001"'
    assert_includes client.queries.first, "VALUES ?expectedType { wd:Q11424 }"
    assert_includes client.queries.first, "wdt:P31/wdt:P279* ?expectedType"
    assert_includes client.queries.first, "duplicateSeed"
    assert_includes client.queries.first, "OPTIONAL {"
    assert_empty source.discover_verified("Q1", imdb: "tt1000001", kind: "movie", relation: "music").last
    _stdout, stderr = capture_io do
      assert_raises(ScreenResearchSources::SourceFailure) do
        source.discover_verified("Q1", imdb: "tt1000001", kind: "movie", relation: "subject")
      end
    end
    diagnostic = JSON.parse(stderr)
    assert_equal "empty_or_invalid_identity", diagnostic.fetch("code")
    assert_equal "discover_verified", diagnostic.fetch("phase")
    refute_includes stderr, "tt1000001"
  end

  test "HTTP status is redacted and distinguishes throttling from invalid data" do
    client = Object.new
    client.define_singleton_method(:query) { |_| raise ScreenResearchSources::SourceFailure.new(:http_status, http_status: 429) }
    _stdout, stderr = capture_io do
      assert_raises(ScreenResearchSources::SourceFailure) do
        ScreenResearchSources.new(client).discover_verified("Q1", imdb: "tt1000001", kind: "movie", relation: "director")
      end
    end
    assert_equal 429, JSON.parse(stderr).fetch("http_status")
    refute_includes stderr, "Q1"
  end

  test "Wikipedia search only accepts exact Wikibase identity and returns bounded attributed context" do
    client = Object.new
    queries = []
    client.define_singleton_method(:context) do |label|
      queries << label
      {"query" => {"pages" => [
        {"pageid"=>123, "title"=>"Seed", "ns"=>0, "pageprops"=>{"wikibase_item"=>"Q1"}, "extract"=>"Context "*100},
        {"pageid"=>234, "title"=>"Different", "ns"=>0, "pageprops"=>{"wikibase_item"=>"Q2"}, "extract"=>"Other"}
      ]}}
    end
    data = ScreenResearchSources.new(client).context("Q1", "Public Seed")
    assert_equal ["Public Seed"], queries
    assert_equal "https://en.wikipedia.org/?curid=123", data.fetch("source")
    assert_operator data.fetch("context").length, :<=, 300
    assert_nil ScreenResearchSources.new(client).context("Q3", "Public Seed")
  end

  test "saga identity queries direct verified franchise memberships and album uses release group property" do
    client = Fake.new([bindings({"seedLabel"=>"Franchise"}), bindings({"seed"=>entity("Q5"),"seedLabel"=>"Album","matchingType"=>"yes"})], [])
    sources = ScreenResearchSources.new(client)
    assert_empty sources.discover_verified("Q1", imdb:"Q1", kind:"saga", relation:"franchise").last
    assert_includes client.queries.first, "?candidate wdt:P8345 ?seed"
    assert_includes client.queries.first, "wd:Q196600 wd:Q24856"
    assert_equal "Q5", sources.resolve("11111111-aaaa-aaaa-aaaa-111111111111", kind:"album").fetch("qid")
    assert_includes client.queries.last, "wdt:P436"
    assert_raises(Unavailable) { sources.resolve("tt1000001", kind:"album") }
  end

  private
  def entity(id) = "http://www.wikidata.org/entity/#{id}"
  def bindings(*rows) = { "results" => { "bindings" => rows.map { |row| row.transform_values { |value| { "value" => value } } } } }
end
