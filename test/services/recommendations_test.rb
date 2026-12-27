require "test_helper"

class RecommendationsTest < ActiveSupport::TestCase
  test "home ranking favors local tastes, excludes played titles and selects one item per collection" do
    source = MediaSource.new(location: "test-catalog")
    profile = Profile.create!(name: "Recommender")
    recent = Time.utc(2026, 12, 21)
    watched = add_item(source, "Watched", genre: "Drama", at: recent)
    profile.media_activities.create!(media_item: watched, favorite: true, completed: true, position: 60, duration: 60)
    collection = MediaCollection.create!(source_key: source.key, relative_path: "test-series", title: "Series",
      kind: "series", category: "movies", search_text: "series", scan_token: "test")
    best_episode = add_item(source, "Best episode", genre: "Drama", at: recent + 1.day, collection: collection)
    add_item(source, "Older episode", genre: "Drama", at: recent, collection: collection)
    first_tie = add_item(source, "Z title", genre: "Drama", at: recent)
    second_tie = add_item(source, "A title", genre: "Drama", at: recent)
    other = add_item(source, "Other genre", genre: "Adventure", at: recent + 2.days)

    assert_equal [best_episode, first_tie, second_tie, other],
      Recommendations.new(profile, MediaItem.in_source(source)).picks(external: false)
  end

  private

  def add_item(source, title, genre:, at:, collection: nil)
    MediaItem.create!(source_key: source.key, relative_path: "#{title}.mp4", title: title,
      kind: collection ? "episode" : "movie", category: "movies", year: 2020,
      media_collection: collection, search_text: title.downcase, scan_token: "test",
      byte_size: 1, file_modified_at: at, genres: [genre])
  end
end
