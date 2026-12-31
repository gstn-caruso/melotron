require "test_helper"

class ScreenTitleImdbPopularityTest < ActiveSupport::TestCase
  test "verified votes accept a manually confirmed current title and reject conflicting or stale facts" do
    entry = movie
    entry.imdb_match_decisions.create!(imdb_id: "tt1234567", media_identity: entry.imdb_match_identity, status: "confirmed")
    entry.reload
    record_votes(entry, "tt1234567", 100)
    assert_equal "tt1234567", entry.reload.verified_imdb_id
    assert_equal 100, entry.verified_imdb_votes
    record_votes(entry, "tt1234568", 200)
    assert_nil entry.reload.verified_imdb_votes
    record_votes(entry, "tt1234567", 300, identity: "stale")
    assert_nil entry.reload.verified_imdb_votes
    record_votes(entry, "tt1234567", 400)
    entry.imdb_match_decisions.first.update!(status: "rejected")
    assert_nil entry.reload.verified_imdb_id
    assert_nil entry.verified_imdb_votes
  end

  test "only a well formed current official identity and positive vote count establish popularity" do
    entry = movie
    entry.create_imdb_title_match!(imdb_id: "malformed", media_identity: entry.imdb_match_identity, rating: 9)
    record_votes(entry.reload, "malformed", 10000)
    assert_nil entry.reload.verified_imdb_id
    assert_nil entry.verified_imdb_votes
    entry.imdb_title_match.update!(imdb_id: "tt1234567")
    record_votes(entry.reload, "tt1234567", 100)
    assert_equal "tt1234567", entry.reload.verified_imdb_id
    assert_equal 100, entry.verified_imdb_votes
    record_votes(entry, "tt1234567", "100")
    assert_nil entry.reload.verified_imdb_votes
    entry.update!(title: "Changed")
    assert_nil entry.reload.verified_imdb_id
    assert_nil entry.verified_imdb_votes
  end

  private

  def movie
    MediaItem.create!(source_key: "fixture", kind: "movie", category: "Películas",
      relative_path: "Film.mp4", title: "Film", search_text: "film",
      byte_size: 1, file_modified_at: Time.current, scan_token: "test")
  end

  def record_votes(entry, id, votes, identity: entry.imdb_match_identity)
    entry.record_catalog_metadata("imdb", { "match_identity" => identity, "num_votes" => votes }, input_id: id)
  end
end
