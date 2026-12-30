require "test_helper"
require "tmpdir"

class LegacyDomainIdentityTest < ActionDispatch::IntegrationTest
  LegacyGroup = Class.new(ApplicationRecord) { self.table_name = "media_collections" }
  LegacyItem = Class.new(ApplicationRecord) { self.table_name = "media_items" }
  LegacyPlaylist = Class.new(ApplicationRecord) { self.table_name = "music_playlists" }
  LegacyPlaylistEntry = Class.new(ApplicationRecord) { self.table_name = "music_playlist_entries" }

  test "typed catalogue and reindex preserve preexisting user records, routes and references" do
    Dir.mktmpdir("legacy-catalog") do |root|
      previous = ENV["MELOTRON_MEDIA_SOURCE"]
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      source = MediaSource.new
      profile = Profile.create!(name: "Synthetic")
      album = legacy_group(source, "Música/Artista/Disco", "album", "Disco")
      series = legacy_group(source, "Series/Show", "series", "Show", series_slug: "existing-show")
      movie = legacy_item(source, root, "Películas/Faro/Faro.mkv", "movie", "Faro", movie_slug: "existing-movie")
      episode = legacy_item(source, root, "Series/Show/S01E01.mkv", "episode", "Episode",
        media_collection_id: series.id, season: 1, episode: 1)
      track = legacy_item(source, root, "Música/Artista/Disco/01 Silencio.flac", "track", "Silencio",
        media_collection_id: album.id, track: 1)
      played = 3.days.ago
      activity = profile.media_activities.create!(media_item_id: movie.id, position: 42, duration: 120, played_at: played, favorite: true)
      listened = profile.media_activities.create!(media_item_id: track.id, position: 9, duration: 15, played_at: played)
      listen = listened.track_listens.create!(playback_id: "a" * 32, created_at: played)
      consumption = listened.playback_consumptions.create!(playback_id: "b" * 32, month: played.to_date.beginning_of_month, milliseconds: 9000)
      favorite = profile.collection_favorites.create!(media_collection_id: album.id)
      comments = [
        profile.media_comments.create!(media_item_id: movie.id, body: "Synthetic movie comment"),
        profile.media_comments.create!(media_collection_id: series.id, body: "Synthetic series comment")
      ]
      ratings = [
        profile.media_ratings.create!(media_item_id: movie.id, rating: 4),
        profile.media_ratings.create!(media_collection_id: series.id, rating: 5)
      ]
      playlist = LegacyPlaylist.create!(profile_id: profile.id, source_key: source.key, title: "Legacy audio")
      entries = [1, 2].map do |position|
        LegacyPlaylistEntry.create!(music_playlist_id: playlist.id, media_item_id: track.id, position: position)
      end
      durable = [profile, activity, listened, listen, consumption, favorite, *comments, *ratings, playlist, *entries]
      snapshots = durable.map(&:attributes)
      assert_equal [Movie, Episode, Track], [movie, episode, track].map { |entry| MediaItem.find(entry.id).class }
      assert_equal [Album, Series], [album, series].map { |entry| CatalogGroup.find(entry.id).class }
      assert_equal "collection:#{series.id}", CatalogWorkDesignInput.reference(Series.find(series.id))
      assert_equal "item:#{movie.id}", CatalogWorkDesignInput.reference(Movie.find(movie.id))
      assert_equal album.id, GlobalID::Locator.locate("gid://#{GlobalID.app}/MediaCollection/#{album.id}").id
      assert_equal episode.id, GlobalID::Locator.locate("gid://#{GlobalID.app}/MediaItem/#{episode.id}").id
      assert_equal playlist.id, GlobalID::Locator.locate("gid://#{GlobalID.app}/MusicPlaylist/#{playlist.id}").id
      assert_equal entries.last.id, GlobalID::Locator.locate("gid://#{GlobalID.app}/MusicPlaylistEntry/#{entries.last.id}").id

      assert_equal 3, LibraryScan.new(source).call
      assert_equal [movie.id, episode.id, track.id].sort, MediaItem.in_source(source).ids.sort
      assert_equal [album.id, series.id].sort, CatalogGroup.in_source(source).ids.sort
      assert_equal snapshots, durable.map { |row| row.reload.attributes }
      assert_equal [track.id, track.id], Playlist.find(playlist.id).entries.map(&:media_item_id)
      assert_equal [1, 2], Playlist.find(playlist.id).entries.map(&:position)
      assert_equal 42, activity.reload.resume_position
      assert_equal 1, profile.media_activities.with_listen_totals.find(listened.id).listen_count

      post sign_in_path, params: { profile_id: profile.id }
      get movie_path("existing-movie")
      assert_response :success
      assert_select ".discussion", text: /Synthetic movie comment/
      get series_path("existing-show")
      assert_response :success
      assert_select ".discussion", text: /Synthetic series comment/
      get music_playlist_path(playlist.id)
      assert_response :success
      assert_select "[data-audio-track]", count: 2
      get favorites_path
      assert_response :success
      get history_path
      assert_response :success
      assert_select ".history-list a[href=?]", media_item_path(Movie.find(movie.id), reproducir: 1)
      assert_equal snapshots, durable.map { |row| row.reload.attributes }
    ensure
      ENV["MELOTRON_MEDIA_SOURCE"] = previous
    end
  end

  private

  def legacy_group(source, path, kind, title, **extra)
    LegacyGroup.create!({ source_key: source.key, relative_path: path, kind: kind,
      category: path.split("/").first, title: title, search_text: title, scan_token: "legacy" }.merge(extra))
  end

  def legacy_item(source, root, path, kind, title, **extra)
    absolute = File.join(root, path)
    FileUtils.mkdir_p(File.dirname(absolute))
    File.binwrite(absolute, "synthetic indexed file")
    stat = File.stat(absolute)
    LegacyItem.create!({ source_key: source.key, relative_path: path, kind: kind, category: path.split("/").first,
      title: title, search_text: title, scan_token: "legacy", byte_size: stat.size, file_modified_at: stat.mtime.floor(6) }.merge(extra))
  end
end
