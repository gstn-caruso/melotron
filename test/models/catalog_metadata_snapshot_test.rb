require "test_helper"

class CatalogMetadataSnapshotTest < ActiveSupport::TestCase
  test "positive and empty results expire according to their meaning" do
    now = Time.utc(2026, 12, 27)
    snapshot = CatalogMetadataSnapshot.new(["identity"], { "identity" => ["identity"], "sources" => {
      "positive" => { "url" => "https://example.test", "checked_at" => (now - 89.days).to_i },
      "empty" => { "checked_at" => (now - 7.days).to_i }
    } })

    assert snapshot.fresh?("positive", at: now)
    assert_not snapshot.fresh?("positive", at: now + 1.day)
    assert_not snapshot.fresh?("empty", at: now)
    assert snapshot.fresh?("empty", at: now - 1.second)
    assert_not snapshot.fresh?("absent", at: now)
  end

  test "recording keeps unrelated sources and ignores fields from an obsolete identity" do
    now = Time.utc(2026, 12, 27)
    persisted = { "identity" => ["identity"], "sources" => {
      "embedded" => { "genres" => ["Rock"], "checked_at" => 123 }
    } }
    snapshot = CatalogMetadataSnapshot.new(["identity"], persisted)
    updated = snapshot.recording("musicbrainz", { "tags" => ["Art rock"] }, input_id: "input", at: now)

    assert_equal persisted.dig("sources", "embedded"), updated.dig("sources", "embedded")
    assert_equal({ "tags" => ["Art rock"], "input_id" => "input", "checked_at" => now.to_i }, updated.dig("sources", "musicbrainz"))
    assert_not persisted.fetch("sources").key?("musicbrainz")
    obsolete = CatalogMetadataSnapshot.new(["corrected"], persisted)
    assert_empty obsolete.sources
    assert_equal ["musicbrainz"], obsolete.recording("musicbrainz", {}, at: now).fetch("sources").keys
  end
end
