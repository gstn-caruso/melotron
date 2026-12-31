require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/television_research_protocol")

class TelevisionResearchProtocolTest < ActiveSupport::TestCase
  include MelotronCodexSaga

  class Download
    attr_reader :queries
    def initialize(*pages)
      @pages = pages
      @queries = []
    end
    def query(sparql)
      @queries << sparql
      {"results" => {"bindings" => @pages.shift.map { |row| row.transform_values { |value| {"value" => value} } }}}
    end
  end

  test "a country-scoped tool returns references and publication preserves only sourced candidates" do
    download = Download.new(
      [{"station"=>"http://www.wikidata.org/entity/Q123"},{"station"=>"http://www.wikidata.org/entity/Q456"}],
      [
        {"station"=>"http://www.wikidata.org/entity/Q123","stationLabel"=>"Fixture TV","official"=>"https://fixture.example/tv","provider"=>"youtube_video","provider_id"=>"abcdefghijk"},
        {"station"=>"http://www.wikidata.org/entity/Q123","stationLabel"=>"Fixture TV","official"=>"https://fixture.example/tv","provider"=>"youtube_channel","provider_id"=>"UCabcdefghijklmnopqrstuv"},
        {"station"=>"http://www.wikidata.org/entity/Q456","stationLabel"=>"Private","official"=>"https://hidden.local/tv","provider"=>"youtube_video","provider_id"=>"zyxwvutsrqp"}
      ])
    research = TelevisionResearch.new({"country"=>"AR","cursor"=>nil,"known"=>[]}, sources: TelevisionResearchSources.new(download))
    assert_nil research.prepare
    rows = research.call("television_candidates", {})
    assert_equal 2, download.queries.size
    assert_includes download.queries.first, 'wdt:P297 "AR"'
    assert_equal %w[youtube_video youtube_channel], rows.map { |row| row["provider"] }
    published = research.publish("selection" => [rows.first.fetch("reference")])
    assert_nil published["next_cursor"]
    assert_equal [{"country"=>"AR", "qid"=>"Q123", "name"=>"Fixture TV", "official_url"=>"https://fixture.example/tv",
      "provider"=>"youtube_video", "provider_id"=>"abcdefghijk", "source_url"=>"https://www.wikidata.org/wiki/Q123"}], published["candidates"]
    assert_raises(Unavailable) { research.publish("selection" => ["Q999:youtube_video:badbadbad12"]) }
    assert_raises(Unavailable) { research.call("television_candidates", {}) }
  end

  test "bounded station pages advance past known evidence and rotate after the last page" do
    stations = %w[Q1 Q2 Q3 Q4].map { |qid| {"station"=>"http://www.wikidata.org/entity/#{qid}"} }
    candidate = {"station"=>"http://www.wikidata.org/entity/Q1","stationLabel"=>"Fixture","official"=>"https://fixture.example","provider"=>"youtube_video","provider_id"=>"abcdefghijk"}
    second = candidate.merge("station"=>"http://www.wikidata.org/entity/Q5","provider_id"=>"zyxwvutsrqp")
    download = Download.new(stations,[candidate],[{"station"=>"http://www.wikidata.org/entity/Q5"}],[second],stations,[candidate])
    source = TelevisionResearchSources.new(download)
    page = source.page("AR",cursor:nil)
    assert_equal ["abcdefghijk"],page.fetch("rows").pluck("provider_id")
    assert_equal %w[Q1 Q2 Q3 Q4], page.fetch("stations")
    assert_equal "Q4",page.fetch("next_cursor")
    query = download.queries[1]
    assert_equal 4, query.scan("wdt:P1651").size
    assert_equal 4, query.scan("wdt:P2397").size
    refute_includes query, "NOT IN"
    assert_equal 4, query.scan("LIMIT 2").size
    assert_equal 4, query.scan("LIMIT 1").size
    later = source.page("AR",cursor:"Q4")
    assert_nil later["next_cursor"]
    assert_equal ["zyxwvutsrqp"],later["rows"].pluck("provider_id")
    assert_equal page,source.page("AR",cursor:nil)
    assert_includes download.queries[2], 'FILTER(STR(?station) > "http://www.wikidata.org/entity/Q4")'
  end

  test "no-new-evidence page returns a no-turn publication and advances cursor" do
    source = Object.new
    source.define_singleton_method(:page) { |country,cursor:| {"stations"=>%w[Q2 Q3 Q4 Q99],"rows"=>[],"next_cursor"=>"Q99"} }
    research = TelevisionResearch.new({"country"=>"AR","cursor"=>"Q1","known"=>[]},sources:source)
    publication = research.prepare
    assert_equal [],publication.fetch("candidates")
    assert_equal "Q99",publication.fetch("next_cursor")
    assert_empty publication.fetch("observation").fetch("identities")
    assert_raises(Unavailable) { research.publish("selection"=>[]) }
  end


  test "a partial source binding cannot become a completed observation or advance rotation" do
    stations = %w[Q1 Q2 Q3 Q4].map { |qid| {"station"=>"http://www.wikidata.org/entity/#{qid}"} }
    incomplete = {"station"=>"http://www.wikidata.org/entity/Q1","stationLabel"=>"Fixture","official"=>"https://fixture.example",
      "provider"=>"youtube_video"} # Missing ID from a mandatory SPARQL binding.
    source = TelevisionResearchSources.new(Download.new(stations,[incomplete]))
    research = TelevisionResearch.new({"country"=>"AR","cursor"=>nil,"known"=>[]},sources:source)
    assert_raises(Unavailable) { research.prepare }
  end

  test "a no-turn receipt cannot discard unseen evidence or change identities behind a known fingerprint" do
    data = TelevisionResearchProtocol.inventory(TelevisionResearchProtocol.request(country:"AR"))
    observation = {"digest"=>"a"*64,"identities"=>["youtube_video:abcdefghijk"]}
    publication = {"candidates"=>[],"next_cursor"=>nil,"observation"=>observation}
    receipt = {"publication"=>publication,"attempt"=>{"turn_started"=>false,"tokens"=>nil}}
    assert_raises(Unavailable) { TelevisionResearchProtocol.validate_receipt(data,receipt) }
    assert_equal receipt,TelevisionResearchProtocol.validate_receipt(data.merge("observed"=>observation),receipt)
    data["observed"] = observation.merge("identities"=>[])
    assert_raises(Unavailable) { TelevisionResearchProtocol.validate_result(data,publication) }
  end

  test "input and output cannot supply arbitrary URL, country, iframe or provider" do
    assert_raises(Unavailable) { TelevisionResearchProtocol.request(country: 'AR" UNION {}') }
    assert_raises(Unavailable) { TelevisionResearchProtocol.inventory(TelevisionResearchProtocol.request(country:"AR").merge("url"=>"https://unknown.example")) }
    valid = {"country"=>"AR", "qid"=>"Q123", "name"=>"Fixture", "official_url"=>"https://fixture.example/tv",
      "provider"=>"youtube_video", "provider_id"=>"abcdefghijk", "source_url"=>"https://www.wikidata.org/wiki/Q123"}
    [{"country"=>"VE"}, {"official_url"=>"https://user:password@fixture.example"}, {"official_url"=>"https://fixture.example/?token=x"}, {"official_url"=>"https://fixture.example/live.m3u8"},
      {"provider"=>"iframe"}, {"provider_id"=>"https://evil.example/embed"}, {"source_url"=>"https://evil.example"}, {"stream_url"=>"https://evil.example/a.m3u8"}].each do |changes|
      assert_raises(Unavailable) { TelevisionResearchProtocol.validate_result({"country"=>"AR","cursor"=>nil,"known"=>[]}, {"candidates"=>[valid.merge(changes)],"next_cursor"=>nil,"observation"=>{"digest"=>"a"*64,"identities"=>["youtube_video:abcdefghijk"]}}) }
    end
  end
end
