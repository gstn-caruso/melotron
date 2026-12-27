require "test_helper"

class HomeRecommendationRankingTest < ActiveSupport::TestCase
  Item = Data.define(:id, :title, :original_title, :kind, :year, :category, :artist, :genres,
    :media_collection_id, :file_modified_at, :local_imdb_id)
  Activity = Data.define(:media_item, :completed, :completed_at, :favorite, :position, :percent, :rating) do
    def completed?
      completed
    end
  end

  test "pure ranking excludes viewed items, honors ties and keeps one representative of each collection" do
    viewed = item(1)
    most_recent = item(2, collection: 7, at: Time.utc(2026, 12, 22))
    older_episode = item(3, collection: 7)
    first = item(4)
    second = item(5)
    signals = RecommendationSignals.new(activities: [
      Activity.new(viewed, true, nil, true, 60, 100, nil)
    ])
    ranking = HomeRecommendationRanking.new(signals)
    entries = [viewed, second, first, older_episode, most_recent]

    assert_equal [most_recent, first, second], ranking.picks(entries, limit: 10)
    assert_equal [most_recent, first], ranking.picks(entries, limit: 2)
  end

  test "external signals select unseen titles, normalize names and learn from IMDb ratings" do
    rated = item(1, title: "Rated", imdb_id: "tt1234567")
    watched = item(2, title: "Watched")
    watchlist = item(3, original_title: "Órbita pendiente")
    related = item(4)
    signals = RecommendationSignals.new(activities: [],
      watched: [{ "title" => "Watched", "year" => 2020 }],
      watchlist: [{ "title" => "orbita pendiente", "year" => 0 }],
      imdb_import: { "tt1234567" => { "title" => "Rated", "year" => 2020, "rating" => 8 } })

    assert_equal [watchlist, related],
      HomeRecommendationRanking.new(signals).picks([rated, watched, related, watchlist], limit: 10)
  end

  test "negative viewing preferences do not recommend similar titles while artist signals remain independent" do
    disliked = item(1)
    similar = item(2)
    music = item(3, kind: "track", category: "music", artist: "Fusión", genres: [])
    signals = RecommendationSignals.new(
      activities: [Activity.new(disliked, false, nil, false, 0, 0, 1)],
      artists: ["fusion"]
    )

    assert_equal [music], HomeRecommendationRanking.new(signals).picks([disliked, similar, music], limit: 10)
  end

  private

  def item(id, title: "Item #{id}", original_title: nil, kind: "movie", category: "movies", genres: ["Drama"],
    artist: nil, collection: nil, at: Time.utc(2026, 12, 21), imdb_id: nil)
    Item.new(id, title, original_title, kind, 2020, category, artist, genres, collection, at, imdb_id)
  end
end
