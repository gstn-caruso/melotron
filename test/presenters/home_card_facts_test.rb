require "test_helper"

class HomeCardFactsTest < ActiveSupport::TestCase
  test "confirmed runtime, local revision override and unknown duration preserve actual source" do
    source = MediaSource.new
    item = MediaItem.create!(source_key: source.key, kind: "movie", category: "Películas", title: "Fixture",
      relative_path: "Fixture.mp4", search_text: "fixture", scan_token: "test", byte_size: 1,
      file_modified_at: Time.current, genres: ["Action", "Drama"])
    assert_equal "Acción", HomeCardFacts.new(item).genre
    assert_nil HomeCardFacts.new(item).duration
    item.create_imdb_title_match!(imdb_id: "tt1234567", media_identity: item.imdb_match_identity)
    item.record_catalog_metadata("imdb", { "runtime_minutes" => 120, "match_identity" => item.imdb_match_identity }, input_id: "tt1234567")
    assert_equal "2 h", HomeCardFacts.new(item.reload).duration
    item.create_file_metadata!(byte_size: item.byte_size, file_modified_at: item.file_modified_at,
      data: { "format" => { "duration" => "6840" } })
    assert_equal "1 h 54 min", HomeCardFacts.new(item.reload).duration
    item.update!(byte_size: 2)
    assert_equal "2 h", HomeCardFacts.new(item).duration
    item.update!(title: "Changed")
    assert_nil HomeCardFacts.new(item).duration
  end

  test "series never uses title-level runtime as total duration" do
    source = MediaSource.new
    series = MediaCollection.create!(source_key: source.key, kind: "series", category: "Series", title: "Fixture series",
      relative_path: "Fixture series", search_text: "fixture", scan_token: "test")
    series.create_imdb_title_match!(imdb_id: "tt1234568", media_identity: series.imdb_match_identity)
    series.record_catalog_metadata("imdb", { "runtime_minutes" => 47, "match_identity" => series.imdb_match_identity }, input_id: "tt1234568")
    assert_nil HomeCardFacts.new(series).duration
  end
end
