require "test_helper"
require "tmpdir"

class NfoMetadataReaderTest < Minitest::Test
  def test_empty_and_unparseable_files_have_no_metadata
    assert_empty read("")
    assert_empty read("plain text with no root")
  end

  def test_title_year_genres_credits_and_provider_ids
    data = read(<<~XML)
      <movie>
        <title> Faro </title><originaltitle> Lighthouse </originaltitle><artist> Artista </artist><premiered>2020</premiered>
        <genre> Drama </genre><genre> </genre><genre>Aventura</genre>
        <tag> Mar </tag><tag> </tag>
        <uniqueid type="imdb">TT1234567</uniqueid><uniqueid type="tmdb">42</uniqueid>
        <ratings><rating name="imdb"><value>7.2</value></rating></ratings>
        <director>Ana</director><actor><name>Sol</name><role>Capitana</role></actor>
        <cast><name>Luz</name><role>Marinera</role></cast>
        <actor><name> </name></actor>
      </movie>
    XML
    assert_equal "Faro", data.fetch(:title)
    assert_equal "Lighthouse", data.fetch(:original_title)
    assert_equal "Artista", data.fetch(:artist)
    assert_equal "2020", data.fetch(:year)
    assert_equal %w[Drama Aventura], data.fetch(:genres)
    assert_equal "tt1234567", data.fetch(:imdb_id)
    assert_equal 42, data.fetch(:tmdb_id)
    assert_equal 7.2, data.fetch(:imdb_rating)
    assert_equal({
      "tags" => ["Mar"], "genres" => %w[Drama Aventura],
      "credits" => {
        "director" => [{ "name" => "Ana" }],
        "artist" => [{ "name" => "Artista" }],
        "cast" => [{ "name" => "Luz", "role" => "Marinera" }, { "name" => "Sol", "role" => "Capitana" }]
      }
    }, data.fetch(:catalog_metadata))
  end

  def test_first_description_and_first_translation_per_language_are_preserved
    data = read(<<~XML)
      <movie>
        <plot xml:lang="es-AR"> Castellano </plot>
        <synopsis lang="en_US"> English </synopsis>
        <review lang="es">Repetido</review>
        <outline>Sin idioma</outline>
        <plot>Otro</plot>
      </movie>
    XML
    assert_equal "Castellano", data.fetch(:description)
    assert_equal({ "es" => "Castellano", "en" => "English" }, data.fetch(:localized_descriptions))
    assert_equal "Sin idioma", data.fetch(:unlabeled_description)
  end

  def test_oversized_files_and_symbolic_links_are_ignored
    xml = "<movie><title>Faro</title></movie>"
    assert_equal "Faro", read(xml.ljust(256 * 1024)).fetch(:title)
    assert_empty read(xml.ljust(256 * 1024 + 1))
    Dir.mktmpdir do |root|
      file = Pathname(root).join("movie.nfo")
      file.write(xml)
      link = Pathname(root).join("link.nfo")
      link.make_symlink(file)
      assert_empty NfoMetadataReader.new.read(link)
    end
  end

  def test_invalid_provider_values_are_not_imported
    data = read('<movie><id>not-imdb</id><tmdbid>0</tmdbid><ratings><rating name="imdb"><value>11</value></rating></ratings></movie>')
    assert_nil data.fetch(:imdb_id)
    assert_nil data.fetch(:tmdb_id)
    assert_nil data.fetch(:imdb_rating)
  end

  private

  def read(contents)
    Dir.mktmpdir do |root|
      file = Pathname(root).join("movie.nfo")
      file.write(contents)
      NfoMetadataReader.new.read(file)
    end
  end
end
