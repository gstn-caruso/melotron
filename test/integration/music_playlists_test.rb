require "test_helper"
require "stringio"
require "zlib"

class MusicPlaylistsTest < ActionDispatch::IntegrationTest
  setup do
    @source = MediaSource.new
    @profile = Profile.create!(name: "Ana listas")
    @other = Profile.create!(name: "Luz listas")
    @first = track("Tema uno", "Música/Disco A/uno.flac")
    @second = track("Tema dos", "Música/Disco B/dos.flac")
    @foreign = track("Fuera", "Música/otro.flac", source_key: "other")
    @video = track("Video", "Video.mp4", kind: "movie")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  test "create, edit, reorder and export a private playlist with repeated local tracks" do
    post music_playlists_path, params: { music_playlist: { title: "Mi selección" } }
    playlist = @profile.music_playlists.sole
    assert_redirected_to edit_music_playlist_path(playlist)

    patch music_playlist_path(playlist), params: { music_playlist: { title: "Selección propia" } }
    assert_redirected_to edit_music_playlist_path(playlist)
    [@first, @second, @first].each do |track|
      post music_playlist_entries_path(playlist), params: { media_item_id: track.id }
      assert_redirected_to edit_music_playlist_path(playlist, anchor: "playlist-edit-tracks")
    end
    entries = playlist.entries.reload.to_a
    assert_equal [@first.id, @second.id, @first.id], entries.map(&:media_item_id)
    patch music_playlist_entry_path(playlist, entries[1]), params: { direction: "up" }
    assert_equal [@second.id, @first.id, @first.id], playlist.entries.reload.map(&:media_item_id)

    get music_playlist_path(playlist)
    assert_response :success
    assert_select ".playlist-view h1", text: "Selección propia"
    assert_select "[data-album-player][data-playlist-id=?]", playlist.reload.playback_id
    assert_select ".album-actions a[data-album-fallback][href=?]", media_item_path(@second, reproducir: 1), count: 1
    assert_select ".album-actions button[data-album-play][hidden][data-remote-focus]", count: 1
    assert_select ".album-actions button[data-queue-add-all][hidden][aria-label=?]", I18n.t("player.enqueue_at_end"), count: 1 do
      assert_select "svg", count: 1
    end
    assert_select ".album-track-columns[aria-hidden=true]", count: 1
    assert_equal [media_stream_path(@second), media_stream_path(@first), media_stream_path(@first)],
      css_select("[data-audio-track]").map { |node| node["data-stream-url"] }
    assert_equal 3, css_select("[data-audio-track]").map { |node| node["data-playlist-entry-id"] }.uniq.size
    get browse_path, params: { tipo: "music" }
    assert_select ".media-playlist[href=?]", music_playlist_path(playlist) do
      assert_select ".card-image > .card-fallback > svg", count: 1
      assert_select ".card-image > img[alt=''][loading=lazy][decoding=async][data-hide-on-error][src=?]", cover_music_playlist_path(playlist), count: 1
    end
    get export_music_playlist_path(playlist)
    assert_response :success
    assert_equal "#EXTM3U\n./Música/Disco B/dos.flac\n./Música/Disco A/uno.flac\n./Música/Disco A/uno.flac\n", response.body

    delete music_playlist_entry_path(playlist, entries[2])
    assert_equal [@second.id, @first.id], playlist.entries.reload.map(&:media_item_id)
    assert MediaItem.exists?(@first.id)
    delete music_playlist_path(playlist)
    assert_redirected_to music_playlists_path
    assert MediaItem.exists?(@second.id)
  end

  test "import accepts UTF-8 library-relative paths only, reports skipped lines and preserves order" do
    contents = "\uFEFF#EXTM3U\r\n./Música/Disco B/dos.flac\r\n../etc/passwd\r\nhttps://foo.test/a.mp3\r\n" \
      "/Música/Disco A/uno.flac\r\nC:\\Music\\foo.mp3\r\nMúsica/faltante.flac\r\nMúsica/Disco A/uno.flac\r\nMúsica/otro.flac\r\nVideo.mp4\r\n./Música/Disco B/dos.flac\r\n"
    upload = Rack::Test::UploadedFile.new(StringIO.new(contents), "audio/x-mpegurl", original_filename: "lista.m3u8")
    assert_difference -> { @profile.music_playlists.count }, 1 do
      post import_music_playlists_path, params: { title: "Importada", playlist_file: upload }
    end
    playlist = @profile.music_playlists.sole
    assert_equal [@second.id, @first.id, @second.id], playlist.entries.map(&:media_item_id)
    assert_redirected_to music_playlist_path(playlist)
    follow_redirect!
    assert_select ".notice", text: /7/
  end

  test "other profiles cannot view, export, edit or delete playlists or add non-library entries" do
    playlist = @profile.music_playlists.create!(source_key: @source.key, title: "Privada")
    [@foreign, @video].each do |entry|
      post music_playlist_entries_path(playlist), params: { media_item_id: entry.id }
      assert_response :not_found
    end
    assert_empty playlist.entries
    post sign_out_path
    post sign_in_path, params: { profile_id: @other.id }
    get music_playlist_path(playlist)
    assert_response :not_found
    get cover_music_playlist_path(playlist)
    assert_response :not_found
    get export_music_playlist_path(playlist)
    assert_response :not_found
    patch music_playlist_path(playlist), params: { music_playlist: { title: "No" } }
    assert_response :not_found
    post music_playlist_entries_path(playlist), params: { media_item_id: @first.id }
    assert_response :not_found
    delete music_playlist_path(playlist)
    assert_response :not_found
    assert_equal "Privada", playlist.reload.title
  end

  test "a valid raster upload is re-encoded and served privately; deceptive images do not replace it" do
    image = uploaded_image(png(2, 2), "cover.png")
    post music_playlists_path, params: { music_playlist: { title: "Con portada", cover: image } }
    playlist = @profile.music_playlists.sole
    assert_redirected_to edit_music_playlist_path(playlist)
    original = playlist.cover_data
    assert original.start_with?("RIFF")
    assert_equal "WEBP", original[8, 4]
    get cover_music_playlist_path(playlist)
    assert_response :success
    assert_equal "image/webp", response.media_type
    assert_equal original, response.body

    patch music_playlist_path(playlist), params: { music_playlist: { title: playlist.title, cover: uploaded_image("<svg/>", "cover.png") } }
    assert_response :unprocessable_content
    assert_equal original, playlist.reload.cover_data
    patch music_playlist_path(playlist), params: { music_playlist: { title: playlist.title, cover: uploaded_image(png(7000, 2), "cover.png") } }
    assert_response :unprocessable_content
    assert_equal original, playlist.reload.cover_data

    post sign_out_path
    post sign_in_path, params: { profile_id: @other.id }
    get cover_music_playlist_path(playlist)
    assert_response :not_found
    post sign_out_path
    post sign_in_path, params: { profile_id: @profile.id }
    patch music_playlist_path(playlist), params: { music_playlist: { title: playlist.title, remove_cover: "1" } }
    assert_redirected_to edit_music_playlist_path(playlist)
    assert_nil playlist.reload.cover_data
    get cover_music_playlist_path(playlist)
    assert_response :not_found
  end

  test "invalid encoding and oversized playlists do not create records; unavailable entries stay removable" do
    [("bad \xFF".b), ("a" * (MusicPlaylistFile::MAX_LINE + 1)), ("x\n" * (MusicPlaylist::MAX_TRACKS + 1)), ""].each do |content|
      upload = Rack::Test::UploadedFile.new(StringIO.new(content), "audio/x-mpegurl", original_filename: "lista.m3u8")
      assert_no_difference -> { @profile.music_playlists.count } do
        post import_music_playlists_path, params: { title: "Inválida", playlist_file: upload }
      end
      assert_redirected_to music_playlists_path
    end
    playlist = @profile.music_playlists.create!(source_key: @source.key, title: "Antes")
    playlist.append_tracks([@first, @second])
    old_playback_id = playlist.reload.playback_id
    @first.update!(available: false)
    get music_playlist_path(playlist)
    assert_response :success
    assert_select ".playlist-unavailable", text: /Tema uno/
    assert_select "[data-audio-track]", count: 1
    delete music_playlist_entry_path(playlist, playlist.entries.first)
    assert_not_equal old_playback_id, playlist.reload.playback_id
    assert MediaItem.exists?(@first.id)
    assert_equal [@second.id], playlist.entries.map(&:media_item_id)
  end


  test "playlist search and rows honor the edited local album metadata without changing export paths" do
    album = MediaCollection.create!(source_key: @source.key, kind: "album", category: "Música",
      title: "Disco A", relative_path: "Música/Disco A", search_text: "disco a", scan_token: "test", artist: "Artista original")
    album.store_manual_metadata!({ "title" => "Disco curado", "credits" => { "artist" => [{ "name" => "Artista corregido" }] } })
    @first.update!(media_collection: album, artist: nil)
    playlist = @profile.music_playlists.create!(source_key: @source.key, title: "Selección")
    playlist.append_tracks([@first])

    get edit_music_playlist_path(playlist, q: "Disco curado")
    assert_response :success
    assert_select "#playlist-add-title + form ~ ul li", count: 1
    assert_select ".playlist-edit-label small", text: "Artista corregido", minimum: 1
    get music_playlist_path(playlist)
    assert_select ".album-track-name small", text: "Artista corregido"
    assert_select "[data-audio-track][data-artist='Artista corregido']"
    get export_music_playlist_path(playlist)
    assert_equal "#EXTM3U\n./Música/Disco A/uno.flac\n", response.body
  end

  private

  def uploaded_image(data, filename)
    Rack::Test::UploadedFile.new(StringIO.new(data), "image/png", original_filename: filename)
  end

  def png(width, height)
    chunk = ->(tag, data) { [data.bytesize].pack("N") + tag + data + [Zlib.crc32(tag + data)].pack("N") }
    rows = ("\x00".b + "\x88\x22\x22".b * width) * height
    "\x89PNG\r\n\x1a\n".b + chunk.call("IHDR", [width, height, 8, 2, 0, 0, 0].pack("NNCCCCC")) +
      chunk.call("IDAT", Zlib::Deflate.deflate(rows)) + chunk.call("IEND", "".b)
  end

  def track(title, path, **attributes)
    MediaItem.create!({ source_key: @source.key, title: title, relative_path: path, category: "Música", kind: "track",
      search_text: MediaText.normalize(title), scan_token: "test", byte_size: 1, file_modified_at: Time.current }.merge(attributes))
  end
end
