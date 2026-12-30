require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/discovery_diversity")

class DiscoveryDiversityTest < ActiveSupport::TestCase
  Rank = MelotronCodexSaga::DiscoveryDiversity

  test "repeated director cannot dominate comparable different relationships and media even if agent ranks it first" do
    director = (1..6).map { |id| candidate(id, "movie", "director") }
    others = [candidate(7, "documentary", "subject"), candidate(8, "music", "soundtrack"),
      candidate(9, "web_video", "video_about"), candidate(10, "artist", "composer")]
    ranking = Rank.new(director + others).select(limit: 5)
    assert_equal 5, ranking.size
    assert_equal 5, ranking.map { |row| Rank.primary_reason(row) }.uniq.size
    assert_equal [8, 9, 10, 1, 7], ranking.map { |row| row.fetch("id") }
    assert Rank.diverse?(ranking)
    assert_equal ranking, Rank.new(director + others).select(limit: 5)
  end

  test "when there is only one motive return fewer instead of forcing variety" do
    candidates = (1..8).map { |id| candidate(id, "movie", "director") }
    assert_equal [1, 2], Rank.new(candidates).select(limit: 5).pluck("id")
    refute Rank.diverse?(candidates.first(3))
  end

  test "different collaborator credits count toward the same repeated motive family" do
    candidates = [candidate(1, "movie", "screenwriter"), candidate(2, "series", "cinematographer"), candidate(3, "short", "cast"),
      candidate(4, "movie", "adaptation"), candidate(5, "documentary", "subject")]
    ranking = Rank.new(candidates).select(limit: 5)
    assert_equal 4, ranking.size
    assert_equal 2, ranking.count { |row| Rank.primary_reason(row) == "collaborator" }
    assert_equal 4, ranking.first.fetch("id")
  end

  private
  def candidate(id, kind, relation)
    { "id" => id, "kind" => kind, "evidence" => [{ "relation" => relation }] }
  end
end
