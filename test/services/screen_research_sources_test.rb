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

  private
  def entity(id) = "http://www.wikidata.org/entity/#{id}"
  def bindings(*rows) = { "results" => { "bindings" => rows.map { |row| row.transform_values { |value| { "value" => value } } } } }
end
