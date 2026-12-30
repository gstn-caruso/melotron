require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/director_research_sources")

class DirectorResearchSourcesTest < ActiveSupport::TestCase
  test "source excludes seed including codirection and returns verified own works separately" do
    source = MelotronCodexSaga::DirectorResearchSources
    queries = []
    download = Object.new
    own = row("Q10", "tt1111111", %w[Q100 Q200])
    related = row("Q20", "tt2222222", %w[Q200 Q300])
    codirected = row("Q30", "tt3333333", %w[Q100 Q300])
    download.define_singleton_method(:query) do |query|
      queries << query
      values = query.include?("FILTER NOT EXISTS { ?work wdt:P57 wd:Q100.") ? [related, codirected] : [own, related]
      { "results" => { "bindings" => values } }
    end
    client = source.new(download)
    assert_equal ["tt1111111"], client.filmography("Q100").fetch("works").pluck("id")
    result = client.related("Q100")
    assert_equal ["tt2222222"], result.pluck("id")
    assert_equal %w[Q200 Q300], result.first.fetch("directors").pluck("id")
    assert_equal "Q900", result.first.fetch("facts").first.fetch("qid")
    assert queries.all? { |query| query.include?("GROUP_CONCAT(DISTINCT STR(?director)") }
    assert_raises(MelotronCodexSaga::Unavailable) { client.related("invalid query") }
  end

  private

  def row(qid, imdb, directors)
    uri = ->(id) { "https://www.wikidata.org/entity/#{id}" }
    { "work" => uri.call(qid), "workLabel" => "Fixture #{qid}", "class" => uri.call("Q11424"), "imdb" => imdb,
      "year" => "1990", "directors" => directors.map(&uri).join("|"), "subject" => uri.call("Q900"),
      "subjectLabel" => "Memory" }.transform_values { |value| { "value" => value } }
  end
end
