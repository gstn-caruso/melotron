require "test_helper"

class CatalogMetadataCoverageTest < ActiveSupport::TestCase
  test "counts only available entries from the configured source and valid provider evidence" do
    source = MediaSource.new(location: "/fictional-library")
    film = movie(source, "Faro")
    film.update!(description: "Sinopsis local", year: 2020, genres: ["Drama"])
    film.record_catalog_metadata("cinemeta", { "url" => "https://www.imdb.com/title/tt1234567/", "imdb_id" => "tt1234567",
      "credits" => { "director" => [{ "name" => "Ana" }] } })
    movie(source, "Costa").record_catalog_metadata("wikidata", {})
    movie(source, "Puerto").update!(available: false)
    movie(MediaSource.new(location: "/other"), "Otra")
    report = CatalogMetadataCoverage.new(source).report.fetch("movie")

    assert_equal 2, report.fetch(:total)
    assert_equal({ covered: 1, missing: 1 }, report.fetch(:fields).fetch(:synopsis))
    assert_equal({ covered: 1, missing: 1 }, report.fetch(:fields).fetch(:genres))
    assert_equal({ covered: 1, missing: 1 }, report.fetch(:fields).fetch(:credits))
    assert_equal 1, report.fetch(:sources).fetch("cinemeta")
    assert_equal 0, report.fetch(:sources).fetch("wikidata")
    film.update!(title: "Identidad distinta")
    assert_equal 0, CatalogMetadataCoverage.new(source).report.fetch("movie").fetch(:sources).fetch("cinemeta")
  end

  test "ignores outdated file metadata and counts current duration" do
    source = MediaSource.new(location: "/fictional-library")
    film = movie(source, "Faro")
    metadata = MediaFileMetadata.create!(media_item: film, byte_size: film.byte_size, file_modified_at: film.file_modified_at,
      data: { "format" => { "duration" => "120" } })
    coverage = CatalogMetadataCoverage.new(source)
    assert_equal 1, coverage.report.fetch("movie").dig(:fields, :file_duration, :covered)
    film.record_catalog_metadata("imdb", { "runtime_minutes" => 90, "match_identity" => film.imdb_match_identity }, input_id: "tt1234567")
    film.update!(byte_size: metadata.byte_size + 1)
    assert_equal 0, coverage.report.fetch("movie").dig(:fields, :file_duration, :covered)
    assert_equal 1, coverage.report.fetch("movie").dig(:fields, :provider_runtime, :covered)
  end

  test "counts imported IMDb facts and Wikipedia only for the current identity" do
    source = MediaSource.new(location: "/fictional-library")
    film = movie(source, "Faro")
    film.record_catalog_metadata("imdb", { "original_title" => "Phare", "start_year" => 2020, "runtime_minutes" => 110,
      "genres" => ["Drama"], "match_identity" => film.imdb_match_identity }, input_id: "tt1234567")
    film.update!(wikipedia_synopses: { "identity" => film.imdb_identity, "translations" => {
      "es" => { "text" => "Sinopsis de prueba", "article" => "Faro" }
    } })
    report = CatalogMetadataCoverage.new(source).report.fetch("movie")

    %i[original_title year provider_runtime genres synopsis].each { |field| assert_equal 1, report.dig(:fields, field, :covered) }
    assert_equal 1, report.dig(:sources, "imdb")
    assert_equal 1, report.dig(:sources, "wikipedia")
    film.update!(title: "Otra identidad")
    report = CatalogMetadataCoverage.new(source).report.fetch("movie")
    %i[original_title year provider_runtime genres synopsis].each { |field| assert_equal 0, report.dig(:fields, field, :covered) }
  end

  private

  def movie(source, title)
    MediaItem.create!(kind: "movie", source_key: source.key, relative_path: "#{title}.mp4", category: "Cine",
      title: title, search_text: title, scan_token: "scan", byte_size: 100, file_modified_at: Time.current)
  end
end
