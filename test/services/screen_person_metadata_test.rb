require "test_helper"
require "tmpdir"

class ScreenPersonMetadataTest < ActiveSupport::TestCase
  test "Wikidata person IDs survive import in both roles, not inferred from names" do
    film = MediaItem.new(id: 27, title: "Fixture", kind: "movie", imdb_id: "tt1234567")
    rows = [
      row("director", "https://www.wikidata.org/entity/Q100", "Ana López"),
      row("director", "https://www.wikidata.org/entity/Q200", "Ana López"),
      row("cast", "https://www.wikidata.org/entity/Q100", "Ana López", "Capitana"),
      row("cast", "https://example.test/not-wikidata", "Solo nombre")
    ]
    transport = Object.new
    transport.define_singleton_method(:get) { |_, **| { "results" => { "bindings" => rows } } }
    credits = MovieCatalogMetadata.new(transport).wikidata([film]).fetch(27).fetch("credits")
    assert_equal %w[Q100 Q200], credits.fetch("director").map { |credit| credit.dig("person", "id") }
    assert_equal "Q100", credits.fetch("cast").first.dig("person", "id")
    assert_equal "Capitana", credits.fetch("cast").first["role"]
    refute credits.fetch("cast").last.key?("person")
  end

  test "Wikidata records director P21 claims including ambiguous claims without guessing" do
    film = MediaItem.new(id: 27, title: "Fixture", kind: "movie", imdb_id: "tt1234567")
    rows = [
      row("director", "https://www.wikidata.org/entity/Q100", "Fixture A", gender: "Q6581072"),
      row("director", "https://www.wikidata.org/entity/Q100", "Fixture A", gender: "Q6581097"),
      row("director", "https://www.wikidata.org/entity/Q200", "Fixture B"),
      row("director", "https://www.wikidata.org/entity/Q300", "Fixture C", gender: "Q6581097"),
      row("cast", "https://www.wikidata.org/entity/Q400", "Fixture D", gender: "Q6581072")
    ]
    transport = Object.new
    transport.define_singleton_method(:get) do |_, query:, **|
      raise "missing P21" unless query.include?("wdt:P21")
      { "results" => { "bindings" => rows } }
    end
    credits = MovieCatalogMetadata.new(transport).wikidata([film]).fetch(27).fetch("credits")
    assert_equal [
      ["Q100", %w[Q6581072 Q6581097]], ["Q200", nil], ["Q300", ["Q6581097"]]
    ], credits.fetch("director").map { |credit| [credit.dig("person", "id"), credit["gender_claims"]] }
    refute credits.fetch("cast").first.key?("gender_claims")
  end

  test "NFO actor and director identities require explicit person provider ID" do
    Dir.mktmpdir do |dir|
      file = Pathname(dir).join("film.nfo")
      file.write(<<~XML)
        <movie>
          <director><name>Ana López</name><uniqueid type="wikidata">Q100</uniqueid></director>
          <actor><name>Ana López</name><uniqueid type="imdb">nm1234567</uniqueid><role>Capitana</role></actor>
          <actor><name>Nombre solo</name><uniqueid type="imdb">tt1234567</uniqueid></actor>
        </movie>
      XML
      credits = NfoMetadataReader.new.read(file).dig(:catalog_metadata, "credits")
      assert_equal({ "provider" => "wikidata", "id" => "Q100" }, credits.fetch("director").first.fetch("person"))
      assert_equal({ "provider" => "imdb", "id" => "nm1234567" }, credits.fetch("cast").first.fetch("person"))
      refute credits.fetch("cast").last.key?("person")
    end
  end

  private

  def row(group, uri, name, role = nil, gender: nil)
    { "localId" => "27", "film" => "https://www.wikidata.org/entity/Q55", "field" => group,
      "value" => uri, "valueLabel" => name, "roleLabel" => role, "gender" => ("https://www.wikidata.org/entity/#{gender}" if gender) }.compact.transform_values { |value| { "value" => value } }
  end
end
