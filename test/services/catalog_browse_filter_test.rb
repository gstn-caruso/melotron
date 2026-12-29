require "test_helper"

class CatalogBrowseFilterTest < ActiveSupport::TestCase
  test "invalid folders are rejected while unknown tabs and orders fall back" do
    rejected = filter(folder: "Missing")
    assert_not rejected.valid?

    request = filter(tab: "invalid", order: "invalid")
    assert request.valid?
    assert_nil request.tab
    assert_nil request.sort
    assert_equal CatalogScores::ORDERS, request.sort_orders
  end

  test "search normalizes and limits input, even when a tab has a specialized view" do
    request = filter(tab: "music", query: "  #{'a' * 130}  ", view: "recent", order: "profiles")

    assert_equal "a" * 120, request.query
    assert request.searching?
    assert_not request.music?
    assert_not request.catalog_landing?
    assert_nil request.music_view
    assert_equal "profiles", request.sort
  end

  test "valid tabs expose only the appropriate sorting and browsing modes" do
    music = filter(tab: "music", view: "invalid", order: "year")
    assert music.music?
    assert_equal "artist", music.music_view
    assert_nil music.sort_orders

    movies = filter(tab: "movies", folder: "Movies", order: "year")
    assert movies.valid?
    assert_equal "Movies", movies.folder
    assert_equal "year", movies.sort

    concerts = filter(tab: "concerts", folder: "Concerts", view: "year")
    assert concerts.concerts?
    assert_equal "Concerts", concerts.concert_category
    assert_equal "year", concerts.concert_view
  end

  private

  def filter(**arguments)
    defaults = { tab: nil, query: nil, folder: nil, category: nil, order: nil, view: nil,
      folders: %w[Movies Music Concerts] }
    CatalogBrowseFilter.new(**defaults.merge(arguments))
  end
end
