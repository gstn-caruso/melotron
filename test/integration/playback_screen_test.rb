require "test_helper"
require "tmpdir"

class PlaybackScreenTest < ActionDispatch::IntegrationTest
  test "preserves the detail, standalone track, album, favorite queue, episode and concert screens" do
    with_library do |root|
      add_file(root, "Música/Suelta.flac")
      add_file(root, "Música/Artista/Disco/01 Inicio.flac")
      add_file(root, "Música/Artista/Disco/02 Final.flac")
      add_file(root, "Series/Órbita/S01E01 - Caída.mp4")
      add_file(root, "Series/Órbita/S01E02 - Regreso.mp4")
      add_file(root, "Series/Órbita/S01E01 - Caída.es.vtt", "WEBVTT\n")
      add_file(root, "Recitales/Artista - En vivo (2009) - DVD1.mp4")
      add_file(root, "Recitales/Artista - En vivo (2009) - DVD2.mp4")
      LibraryScan.new.call
      source = MediaSource.new
      items = MediaItem.in_source(source)
      loose = items.find_by!(title: "Suelta")
      first = items.find_by!(title: "Inicio")
      last = items.find_by!(title: "Final")
      episode = items.find_by!(title: "Caída")
      next_episode = items.find_by!(title: "Regreso")
      concert = items.find_by!(relative_path: "Recitales/Artista - En vivo (2009) - DVD1.mp4")
      profile = Profile.create!(name: "Ana")
      other = Profile.create!(name: "Luz")
      post sign_in_path, params: { profile_id: profile.id }
      post media_activity_path(first), params: { position: 15, duration: 60 }, as: :json
      post media_activity_path(episode), params: { position: 20, duration: 100 }, as: :json
      selection = MediaFiles.new(episode, source).subtitle_preference_key("file-0")
      patch media_subtitle_preference_path(episode), params: { track: selection }, as: :json

      get media_item_path(first)
      assert_response :success
      assert_select "h1", text: "Inicio"
      assert_select ".detail-overview > .back-link", count: 1
      assert_select "a[href=?]", media_item_path(first, reproducir: 1), text: /Continuar/
      assert_select "[data-album-player]", count: 0

      get media_item_path(loose, reproducir: 1)
      assert_response :success
      assert_select ".audio-view h1", text: "Suelta"
      assert_select ".playback-header [data-remote-return][href=?]", browse_path(tipo: "music")
      assert_select ".audio-view [data-start-track]"
      assert_select ".audio-view button.album-play.button.button-primary[data-album-play][hidden]", count: 1
      assert_select "[data-music-session] audio[src=?]", media_stream_path(loose)
      assert_select ".album-dock > .album-dock-body", count: 1
      assert_select ".album-dock-body.glass-surface", count: 0
      assert_select "button[data-audio-stop-after][aria-pressed=false][disabled]", count: 1
      assert_select "template[data-queue-entry-template] [data-queue-action=move-up], template[data-queue-entry-template] [data-queue-action=move-down], template[data-queue-entry-template] [data-queue-index]", count: 0
      assert_select "template[data-queue-entry-template] button[data-queue-action=move][draggable=true][aria-pressed=false]", count: 1
      assert_select "template[data-queue-entry-template] button[data-queue-action=remove]", count: 1

      get media_collection_path(first.media_collection)
      assert_response :success
      assert_select ".album-view h1", text: "Disco"
      assert_select ".album-view .detail-overview > .back-link", count: 0
      assert_select ".album-view a[data-remote-back-fallback][hidden][href=?]", browse_path(tipo: "music"), count: 1
      assert_select ".album-view .detail-actions button[data-album-play][data-remote-focus]", count: 1
      assert_select "a[data-audio-track]", count: 2
      assert_select "#album-track-#{first.id} [data-track-time]", text: "1:00"
      assert_select "[data-audio-track][data-start-track]", count: 0
      get media_item_path(first, reproducir: 1)
      assert_response :success
      assert_select ".album-view h1", text: "Disco"
      assert_select "#album-track-#{first.id}[aria-current=true][data-start-track=true]"
      assert_select "#album-track-#{first.id} [data-track-time]", text: "1:00"
      assert_select "#album-track-#{last.id}"
      assert_select "[data-music-session] audio[data-resume='15.0'][src=?]", media_stream_path(first)

      post favorite_collection_path(first.media_collection), params: { favorite: true }
      get media_item_path(first, reproducir: 1, lista: "music")
      assert_response :success
      assert_select ".audio-view h1", text: "Inicio"
      assert_select "[data-site-page].catalog-detail-page", count: 0
      assert_select ".playback-header [data-remote-return][href=?]", favorites_path
      assert_select "a[data-favorites-next][href=?]", media_item_path(last, reproducir: 1, lista: "music")
      assert_select ".album-view", count: 0

      get media_item_path(episode, reproducir: 1)
      assert_response :success
      assert_select "video[data-resume='20.0'] track[default][src=?]", media_subtitle_path(episode, "file-0")
      assert_select ".video-view > .video-header + .video-stage + [data-video-controls]", count: 1
      assert_select ".video-stage > video + canvas[data-video-seek-frame]", count: 1
      assert_select "[data-video-controls] .video-transport [data-video-toggle]", count: 1
      assert_select ".video-episodes a[aria-current=true][href=?]", media_item_path(episode, reproducir: 1)
      assert_select ".video-episodes a[href=?]", media_item_path(next_episode, reproducir: 1)
      assert_select "main.playback-page"
      assert_select "[data-site-page].catalog-detail-page, .topbar", count: 0
      assert_select ".video-tools > a[href=?]", media_item_path(next_episode, reproducir: 1)
      assert_select ".playback-header [data-remote-return-exact][href=?]", media_item_path(episode), text: "Volver"
      assert_select ".video-header a[href=?]", catalog_home_path, count: 0
      assert_select ".video-home", count: 0
      assert_select "[data-player-loading][data-seek-label=?][hidden]", "Buscando…"
      assert_select "canvas[data-video-seek-frame][width='0'][height='0'][aria-hidden=true][hidden]", count: 1

      get media_item_path(concert, reproducir: 1, de_recital: 1, vista: "artist", categoria: "Rock")
      assert_response :success
      assert_select ".playback-header [data-remote-return-exact][href=?]", browse_path(tipo: "concerts", vista: "artist", categoria: "Rock", recital: concert.id, anchor: "recording_media_item_#{concert.id}")

      post sign_in_path, params: { profile_id: other.id }
      get media_item_path(first, reproducir: 1)
      assert_select "[data-music-session] audio[data-resume]", count: 0
      assert_select "#album-track-#{first.id} [data-track-time]", text: "—"
      get media_item_path(episode, reproducir: 1)
      assert_select "video[data-resume], track[default]", count: 0
    end
  end

  private

  def with_library
    previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("melotron-playback-screen") do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      yield Pathname(directory)
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous_source
  end

  def add_file(root, relative_path, contents = "synthetic media")
    path = root.join(relative_path)
    path.dirname.mkpath
    path.write(contents)
  end
end
