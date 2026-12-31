require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/television_research_protocol")

class TelevisionResearchProtocolTest < ActiveSupport::TestCase
  include MelotronCodexSaga

  class Download
    attr_reader :queries
    def initialize(rows)
      @rows = rows
      @queries = []
    end
    def query(sparql)
      @queries << sparql
      {"results" => {"bindings" => @rows.map { |row| row.transform_values { |value| {"value" => value} } }}}
    end
  end

  test "a country-scoped tool returns references and publication preserves only sourced candidates" do
    download = Download.new([
      {"station" => "http://www.wikidata.org/entity/Q123", "stationLabel" => "Fixture TV", "official" => "https://fixture.example/tv", "video" => "abcdefghijk", "channel" => "UCabcdefghijklmnopqrstuv"},
      {"station" => "http://www.wikidata.org/entity/Q456", "stationLabel" => "Private", "official" => "https://hidden.local/tv", "video" => "abcdefghijk"}
    ])
    research = TelevisionResearch.new("AR", sources: TelevisionResearchSources.new(download))
    rows = research.call("television_candidates", {})
    assert_equal 1, download.queries.size
    assert_includes download.queries.first, 'wdt:P297 "AR"'
    assert_equal %w[youtube_video youtube_channel], rows.map { |row| row["provider"] }
    published = research.publish("selection" => [rows.first.fetch("reference")])
    assert_equal [{"country"=>"AR", "qid"=>"Q123", "name"=>"Fixture TV", "official_url"=>"https://fixture.example/tv",
      "provider"=>"youtube_video", "provider_id"=>"abcdefghijk", "source_url"=>"https://www.wikidata.org/wiki/Q123"}], published["candidates"]
    assert_raises(Unavailable) { research.publish("selection" => ["Q999:youtube_video:badbadbad12"]) }
    assert_raises(Unavailable) { research.call("television_candidates", {}) }
  end

  test "input and output cannot supply arbitrary URL, country, iframe or provider" do
    assert_raises(Unavailable) { TelevisionResearchProtocol.request(country: 'AR" UNION {}') }
    assert_raises(Unavailable) { TelevisionResearchProtocol.inventory(TelevisionResearchProtocol.request(country:"AR").merge("url"=>"https://unknown.example")) }
    valid = {"country"=>"AR", "qid"=>"Q123", "name"=>"Fixture", "official_url"=>"https://fixture.example/tv",
      "provider"=>"youtube_video", "provider_id"=>"abcdefghijk", "source_url"=>"https://www.wikidata.org/wiki/Q123"}
    [{"country"=>"VE"}, {"official_url"=>"https://user:password@fixture.example"}, {"official_url"=>"https://fixture.example/?token=x"}, {"official_url"=>"https://fixture.example/live.m3u8"},
      {"provider"=>"iframe"}, {"provider_id"=>"https://evil.example/embed"}, {"source_url"=>"https://evil.example"}, {"stream_url"=>"https://evil.example/a.m3u8"}].each do |changes|
      assert_raises(Unavailable) { TelevisionResearchProtocol.validate_result({"country"=>"AR"}, {"candidates"=>[valid.merge(changes)]}) }
    end
  end
end
