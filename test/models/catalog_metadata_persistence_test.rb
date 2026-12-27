require "test_helper"

class CatalogMetadataPersistenceTest < ActiveSupport::TestCase
  test "historical documents are visible only for the matching catalog identity" do
    album = media
    album.update!(catalog_metadata: { "identity" => album.catalog_identity, "sources" => {
      "embedded" => { "genres" => ["Rock"], "checked_at" => 123 }
    } })

    assert_equal ["Rock"], album.reload.catalog_genres
    assert_equal 123, album.imported_metadata.dig("embedded", "checked_at")
    album.update!(artist: "Otro artista")
    assert_empty album.reload.imported_metadata
  end

  test "an import merges a partial result with a concurrent update" do
    album = media
    first_reader = MediaCollection.find(album.id)
    second_reader = MediaCollection.find(album.id)
    assert first_reader.record_catalog_metadata("embedded", { "genres" => ["Rock"] })
    assert second_reader.record_catalog_metadata("musicbrainz", { "tags" => ["Progressive"] }, input_id: "recording-id")

    assert_equal ["Rock"], album.reload.catalog_genres
    assert_equal ["Progressive"], album.catalog_topics.fetch(:tags)
    assert_equal "recording-id", album.catalog_metadata_snapshot.input_id("musicbrainz")
  end

  test "an import cannot overwrite metadata of another catalog identity" do
    album = media
    stale_reader = MediaCollection.find(album.id)
    album.update!(title: "Título corregido")
    album.record_catalog_metadata("embedded", { "genres" => ["Tango"] })

    assert_not stale_reader.record_catalog_metadata("musicbrainz", { "genres" => ["Rock"] })
    assert_equal ["Tango"], album.reload.catalog_genres
    assert_empty album.catalog_metadata_snapshot.source("musicbrainz")
  end

  test "an empty response records an attempted import but not a successful result" do
    album = media
    freeze_time do
      assert_not album.record_catalog_metadata("musicbrainz", {})
      assert album.reload.catalog_metadata_snapshot.fresh?("musicbrainz", at: Time.current)
    end
  end

  test "an unavailable entry rejects results" do
    album = media
    reader = MediaCollection.find(album.id)
    album.update!(available: false)
    assert_not reader.record_catalog_metadata("embedded", { "genres" => ["Rock"] })
    assert_empty album.reload.imported_metadata
  end

  private

  def media
    MediaCollection.create!(kind: "album", source_key: "source", relative_path: "album", category: "Música", title: "Disco",
      artist: "Artista", search_text: "disco", scan_token: "scan")
  end
end
