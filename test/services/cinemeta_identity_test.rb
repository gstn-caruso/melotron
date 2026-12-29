require "test_helper"

class CinemetaIdentityTest < ActiveSupport::TestCase
  Film = Data.define(:title, :original_title, :year, :local_imdb_id) do
    def imported_metadata = {}
    def catalog_imdb_id = local_imdb_id
    def imdb_candidate_rejected?(id) = false
  end

  class Catalog
    attr_reader :requests

    def initialize(rows)
      @rows = rows
      @requests = []
    end

    def get(url)
      @requests << url
      if (id = url[%r{/meta/movie/(tt\d+)\.json\z}, 1])
        { "meta" => { "id" => id, "director" => ["Directora"], "cast" => ["Actor"] } }
      elsif (title = url[%r{/catalog/movie/top/search=(.+)\.json\z}, 1])
        { "metas" => @rows.fetch(URI.decode_uri_component(title), []) }
      else
        raise "Unexpected catalog request"
      end
    end
  end

  test "an explicit IMDb identity takes precedence over title matching" do
    catalog = Catalog.new({})
    result = MovieCatalogMetadata.new(catalog).cinemeta(Film.new("Faro", nil, 2020, "tt1234567"))

    assert_equal "tt1234567", result["imdb_id"]
    assert_equal ["#{MovieCatalogMetadata::CINEMETA}/meta/movie/tt1234567.json"], catalog.requests
  end

  test "incomplete credits do not replace a known IMDb identity" do
    catalog = Object.new
    def catalog.get(url)
      raise "Do not search another identity" unless url.end_with?("/meta/movie/tt1234567.json")

      { "meta" => { "id" => "tt1234567", "director" => ["Directora"] } }
    end

    metadata = MovieCatalogMetadata.new(catalog).cinemeta(Film.new("Faro", nil, 2020, "tt1234567"))
    assert_equal "tt1234567", metadata.fetch("imdb_id")
    assert_equal [{ "name" => "Directora" }], metadata.dig("credits", "director")
  end

  test "movie matching checks aliases and the uniquely exact adjacent year" do
    catalog = Catalog.new("La isla" => [candidate("tt1234567", "Isla", "2021")])
    result = MovieCatalogMetadata.new(catalog).cinemeta(Film.new("Una isla", "La isla", 2020, nil))

    assert_equal "tt1234567", result["imdb_id"]
  end

  test "movie matching rejects ambiguous exact candidates" do
    catalog = Catalog.new("Faro" => [candidate("tt1234567", "Faro", "2020"), candidate("tt1234568", "Faro", "2020")])
    assert_empty MovieCatalogMetadata.new(catalog).cinemeta(Film.new("Faro", nil, 2020, nil))
  end

  test "movie matching does not search without year or identity" do
    catalog = Catalog.new({})
    assert_empty MovieCatalogMetadata.new(catalog).cinemeta(Film.new("Faro", nil, nil, nil))
    assert_empty catalog.requests
  end

  private

  def candidate(id, title, year)
    { "id" => id, "name" => title, "releaseInfo" => year, "type" => "movie" }
  end
end
