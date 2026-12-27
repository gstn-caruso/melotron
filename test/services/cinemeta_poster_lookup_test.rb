require "test_helper"

class CinemetaPosterLookupTest < ActiveSupport::TestCase
  Entry = Data.define(:kind, :title, :original_title, :year)

  test "poster lookup accepts an unambiguous series without a specified year" do
    lookup = CinemetaIdentityLookup.new do |resource|
      assert_equal "/catalog/series/top/search=La%20isla.json", resource
      { "metas" => [candidate("tt1234567", "Isla", "2020", "series"), candidate("tt1234568", "Isla", "2020", "movie")] }
    end
    assert_equal "tt1234567", lookup.poster_id(Entry.new("series", "La isla", nil, nil))
  end

  test "poster lookup rejects ambiguous matches and requires an exact year when specified" do
    lookup = CinemetaIdentityLookup.new do |_resource|
      { "metas" => [candidate("tt1234567", "Faro", "2020"), candidate("tt1234568", "Faro", "2020")] }
    end
    assert_nil lookup.poster_id(Entry.new("movie", "Faro", nil, 2020))
    assert_nil lookup.poster_id(Entry.new("movie", "Faro", nil, 2021))
  end

  test "poster lookup does not adopt the adjacent-year policy used by movie metadata" do
    lookup = CinemetaIdentityLookup.new { { "metas" => [candidate("tt1234567", "Faro", "2020")] } }
    entry = Entry.new("movie", "Faro", nil, 2021)
    assert_nil lookup.poster_id(entry)
    assert_equal "tt1234567", lookup.movie_id(entry)
  end

  test "poster lookup preserves title order and falls back to the original alias" do
    resources = []
    lookup = CinemetaIdentityLookup.new do |resource|
      resources << resource
      { "metas" => resource.include?("Original") ? [candidate("tt1234567", "Original", "2020")] : [] }
    end
    assert_equal "tt1234567", lookup.poster_id(Entry.new("movie", "Local", "Original", 2020))
    assert_equal ["/catalog/movie/top/search=Local.json", "/catalog/movie/top/search=Original.json"], resources
  end

  private

  def candidate(id, title, year, kind = "movie")
    { "id" => id, "name" => title, "releaseInfo" => year, "type" => kind }
  end
end
