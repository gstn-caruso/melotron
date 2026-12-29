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

  def row(group, uri, name, role = nil)
    { "localId" => "27", "film" => "https://www.wikidata.org/entity/Q55", "field" => group,
      "value" => uri, "valueLabel" => name, "roleLabel" => role }.compact.transform_values { |value| { "value" => value } }
  end
end
