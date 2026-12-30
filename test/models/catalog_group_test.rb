require "test_helper"

class CatalogGroupTest < ActiveSupport::TestCase
  test "the existing catalog rows resolve to typed album and series without changing identity" do
    album = MediaCollection.create!(attributes("album", "Record"))
    series = MediaCollection.create!(attributes("series", "Show"))
    assert_instance_of Album, MediaCollection.find(album.id)
    assert_instance_of Series, MediaCollection.find(series.id)
    assert_equal album.id, Album.find(album.id).id
    assert_equal series.id, Series.find(series.id).id
    assert_equal "album", album.kind
    assert_equal "series", series.kind
    assert_nil album.series_slug
    assert series.series_slug.present?
    assert_raises(ActiveRecord::RecordNotFound) { Album.find(series.id) }
    assert_raises(ActiveRecord::RecordNotFound) { Series.find(album.id) }
    assert_equal "media_collections", CatalogGroup.table_name
    assert_equal album.id, GlobalID::Locator.locate("gid://#{GlobalID.app}/MediaCollection/#{album.id}").id
  end

  test "typed groups own source-scoped tracks and episodes and retain series metadata associations" do
    album = Album.create!(attributes("album", "Record"))
    series = Series.create!(attributes("series", "Show").merge(distribution: "oad", distribution_source_url: "https://example.invalid/release"))
    track = media("Track", "track", album)
    episode = media("Episode", "episode", series)
    media("Foreign", "track", album, source_key: "other")
    assert_equal [track], album.tracks.to_a
    assert_equal [episode], series.episodes.to_a
    assert_equal album, track.album
    assert_nil track.series
    assert_equal series, episode.series
    assert_nil episode.album
    assert_equal series, episode.series_or_self
    assert series.declared_release?
    refute album.declared_release?
    refute Album.new(attributes("album", "Other").merge(distribution: "oad", distribution_source_url: "https://example.invalid")).valid?
    profile = Profile.create!(name: "Synthetic")
    assert series.rate_by(profile, 3)
    assert_equal series.id, profile.media_ratings.sole.media_collection_id
    assert_equal series, GlobalID::Locator.locate(series.to_global_id.to_s)
  end

  test "a stale typed lock rejects reclassification but never hides an error from its work" do
    album = Album.create!(attributes("album", "Retyped"))
    assert_raises(ActiveRecord::RecordNotFound) do
      album.with_current_catalog_lock { raise ActiveRecord::RecordNotFound, "unrelated lookup" }
    end
    CatalogGroup.where(id: album.id).update_all(kind: "series")
    assert_nil album.reload_current_catalog_entry
    assert_nil album.with_current_catalog_lock { flunk "Stale work must not run" }
    assert_instance_of Series, CatalogGroup.find(album.id)
    assert_equal album.id, CatalogGroup.find(album.id).id
  end

  private

  def media(name, kind, group, source_key: "synthetic")
    MediaItem.create!(media_collection: group, source_key: source_key, relative_path: "#{name}.mkv", kind: kind,
      category: group.category, title: name, search_text: name, byte_size: 1, file_modified_at: Time.current, scan_token: "test")
  end

  def attributes(kind, name)
    { kind: kind, title: name, relative_path: name, source_key: "synthetic", category: kind, search_text: name, scan_token: "test" }
  end
end
