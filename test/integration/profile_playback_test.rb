require "test_helper"
require "tmpdir"

class ProfilePlaybackTest < ActionDispatch::IntegrationTest
  test "offers the profile picker at launch and respects browser language" do
    Profile.create!(name: "Ana", avatar: "cat", password: "ana-private-123")
    headers = { "Accept-Language" => "es;q=0.3,en-US;q=0.9" }

    get root_path, headers: headers
    assert_select "html[lang=en] h1", text: "Who’s watching or listening?"
    assert_select ".profile-choice[data-remote-focus] strong", text: "Ana"
    post sign_up_path, params: { profile: { name: "Luz", avatar: "fox" } }
    assert_redirected_to catalog_home_path
    shared = Profile.find_by!(name: "Luz")
    assert_not shared.password_digest?

    get root_path
    assert_select ".profile-choice strong", text: "Luz"
    post sign_in_path, params: { profile_id: Profile.find_by!(name: "Ana").id }
    assert_redirected_to sign_in_path(perfil: Profile.find_by!(name: "Ana").id)

    post sign_in_path, params: { profile_id: shared.id }
    assert_redirected_to catalog_home_path
    get profiles_path, headers: headers
    assert_select "html[lang=en] h1", text: "My profile"

    get pwa_manifest_path, headers: headers
    assert_equal "en", JSON.parse(response.body).fetch("lang")
    get pwa_service_worker_path
    assert_response :success
  end

  test "music session is a permanent element scoped to the signed-in profile" do
    first = Profile.create!(name: "First")
    second = Profile.create!(name: "Second")

    post sign_in_path, params: { profile_id: first.id }
    get catalog_home_path
    assert_select "#music-session-#{first.id}[data-turbo-permanent][data-music-session]", count: 1
    assert_select "#music-session-#{second.id}", count: 0

    post sign_in_path, params: { profile_id: second.id }
    get catalog_home_path
    assert_select "#music-session-#{first.id}", count: 0
    assert_select "#music-session-#{second.id}[data-turbo-permanent]", count: 1
  end

  test "a resumed measured listening session counts as one history event and one listen across reload" do
    previous = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir do |root|
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      path = Pathname(root).join("Música/Artist/Album/Track.flac")
      path.dirname.mkpath
      path.binwrite("indexed synthetic media")
      LibraryScan.new.call
      track = MediaItem.in_source(MediaSource.new).sole
      profile = Profile.create!(name: "Listener reload")
      post sign_in_path, params: { profile_id: profile.id }
      proof = "a" * 32
      report = ->(position) { playback_evidence(track, profile: profile, id: proof, duration: 100, ranges: [[0, position * 1000]]).merge(position: position, playback_id: "b" * 32) }
      post media_activity_path(track), params: report.call(40), as: :json
      assert_response :no_content
      entry = profile.media_activities.sole
      assert_empty entry.track_listens
      post media_activity_path(track), params: report.call(80), as: :json
      assert_equal 1, response.parsed_body.fetch("listen_count")
      assert_equal [proof], entry.track_listens.pluck(:playback_id)
      assert_equal [proof], entry.playback_consumptions.distinct.pluck(:playback_id)
      assert_equal 80_000, PlaybackHistory.new(profile).events.sole.measured_ms
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous
  end

  test "delayed progress cannot overwrite a newer seek but completed listens are counted once" do
    previous = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir do |root|
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      path = Pathname(root).join("Música/Artist/Album/Track.flac")
      path.dirname.mkpath
      path.binwrite("indexed media")
      LibraryScan.new.call
      track = MediaItem.in_source(MediaSource.new).sole
      profile = Profile.create!(name: "Listener")
      post sign_in_path, params: { profile_id: profile.id }

      session = "a" * 32
      playback = "b" * 32
      common = { duration: 100, progress_session: session, playback_id: playback }

      post media_activity_path(track), params: common.merge(position: 0, progress_sequence: 2), as: :json
      assert_response :no_content
      post media_activity_path(track), params: common.merge(position: 12, progress_sequence: 1), as: :json
      assert_response :no_content
      assert_empty profile.media_activities.played

      post media_activity_path(track), params: common.merge(position: 15, progress_sequence: 4), as: :json
      assert_response :no_content
      entry = profile.media_activities.sole
      played_at = entry.played_at

      %w[c d].each do |arbitrary_id|
        post media_activity_path(track), params: common.merge(playback_evidence(track, profile: profile, id: playback, duration: 100, ranges: [[0, 75_000]]), position: 75, progress_sequence: 3, playback_id: arbitrary_id * 32), as: :json
        assert_equal 1, response.parsed_body.fetch("listen_count")
      end
      assert_equal [playback], entry.track_listens.pluck(:playback_id)
      assert_equal 15, entry.reload.position
      assert_equal played_at, entry.played_at
      assert_not entry.completed?
      assert entry.completed_at

      post media_activity_path(track), params: common.merge(position: 4, progress_sequence: 5), as: :json
      assert_response :no_content
      assert_equal 4, entry.reload.position

      post media_activity_path(track), params: common.merge(position: 50, progress_sequence: 5), as: :json
      assert_response :no_content
      assert_equal 4, entry.reload.position

      post media_activity_path(track), params: common.merge(position: 50, progress_sequence: "bad"), as: :json
      assert_response :unprocessable_content
      assert_equal 4, entry.reload.position
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous
  end

  test "legacy private ratings and reviews persist but only community rating is available" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("melotron-retired-review") do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      File.binwrite(File.join(directory, "Película (2025).webm"), "test film")
      LibraryScan.new.call
      film = MediaItem.in_source(MediaSource.new).sole
      jose = Profile.create!(name: "José")
      luna = Profile.create!(name: "Luna")
      post sign_in_path, params: { profile_id: jose.id }
      post media_activity_path(film), params: playback_evidence(film, profile: jose, id: "f" * 32, duration: 100, ranges: [[0, 75_000]]).merge(position: 75), as: :json
      assert_response :no_content
      legacy = jose.media_activities.sole
      legacy.update!(rating: 4.5, review: "Private fixture review", review_spoilers: true)
      post media_activity_path(film), params: { position: 10, duration: 100 }, as: :json
      assert_not legacy.reload.completed?
      assert legacy.completed_at

      get media_item_path(film)
      assert_response :success
      assert_select "#resena", count: 0
      refute_includes response.body, "Private fixture review"
      post media_discussion_comments_path(tipo: "titulo", id: film.id), params: { feedback: { rating: "4" } }
      assert_response :see_other
      assert_equal 4, film.media_ratings.find_by!(profile: jose).rating

      post sign_in_path, params: { profile_id: luna.id }
      get media_item_path(film)
      assert_response :success
      refute_includes response.body, "Private fixture review"
      assert_empty luna.media_activities
      assert_equal [4.5, "Private fixture review", true], legacy.reload.values_at(:rating, :review, :review_spoilers)
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end

  test "counts separate completed listens and shows the profile's listened tracks" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("melotron-listens") do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      album_path = Pathname(directory).join("Música/Artista/Álbum")
      album_path.mkpath
      album_path.join("01 Repetida.mp3").binwrite("test track")
      album_path.join("02 Parcial.mp3").binwrite("test track")
      Pathname(directory).join("Película (2026).webm").binwrite("test film")
      LibraryScan.new.call
      track = MediaItem.find_by!(title: "Repetida")
      partial = MediaItem.find_by!(title: "Parcial")
      film = MediaItem.find_by!(kind: "movie")
      profile = Profile.create!(name: "Ana")
      other = Profile.create!(name: "Julia")
      first_playback = "1" * 32
      second_playback = "2" * 32
      finish = { position: 100, duration: 100, completed: true }

      post sign_in_path, params: { profile_id: profile.id }
      post media_activity_path(partial), params: { position: 45, duration: 100, playback_id: first_playback }, as: :json
      assert_response :no_content
      post media_activity_path(film), params: playback_evidence(film, profile: profile, id: "f" * 32, duration: 100, ranges: [[0, 75_000]]).merge(position: 75), as: :json
      assert_response :no_content
      get media_collection_path(track.media_collection)
      assert_select "#album-track-#{track.id} [data-track-played='0'][hidden]"

      post media_activity_path(track), params: playback_evidence(track, profile: profile, id: first_playback, duration: 100, ranges: [[0, 75_000]]).merge(position: 75), as: :json
      assert_equal 1, response.parsed_body.fetch("listen_count")
      post media_activity_path(track), params: finish.merge(playback_evidence(track, profile: profile, id: first_playback, duration: 100, ranges: [[0, 100_000]])), as: :json
      assert_equal 1, response.parsed_body.fetch("listen_count")
      get media_collection_path(track.media_collection)
      assert_select "#album-track-#{track.id} [data-track-played='1']:not([hidden]) [data-track-listen-count][hidden]"

      post media_activity_path(track), params: finish.merge(playback_evidence(track, profile: profile, id: second_playback, duration: 100, ranges: [[0, 100_000]])), as: :json
      assert_equal 2, response.parsed_body.fetch("listen_count")
      post media_activity_path(track), params: finish.merge(playback_evidence(track, profile: profile, id: first_playback, duration: 100, ranges: [[0, 100_000]])), as: :json
      assert_equal 2, response.parsed_body.fetch("listen_count")
      post media_activity_path(track), params: { position: 10, duration: 100 }, as: :json
      get media_collection_path(track.media_collection)
      assert_select "#album-track-#{track.id} [data-track-played='2'] [data-track-listen-count]:not([hidden])", text: "2"

      get profiles_path
      assert_select "a[href=?]", history_path(tipo: "music"), text: "Canciones escuchadas"
      get history_path(tipo: "music")
      assert_select "h1", text: "Canciones escuchadas"
      assert_select ".history-list li", count: 1 do
        assert_select "a[href=?] strong", media_item_path(track, reproducir: 1), text: "Repetida"
        assert_select ".history-status small", text: "Escuchada 2 veces"
      end

      post sign_in_path, params: { profile_id: other.id }
      get history_path(tipo: "music")
      assert_select ".history-list li", count: 0
      assert_select ".empty-state h2", text: "Todavía no hay canciones escuchadas"
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end

  test "ignores initial zero progress and bounds playback times" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("melotron-progress") do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      Pathname(directory).join("Película (2025).webm").binwrite("test film")
      LibraryScan.new.call
      film = MediaItem.in_source(MediaSource.new).sole
      profile = Profile.create!(name: "Ana")
      post sign_in_path, params: { profile_id: profile.id }

      post media_activity_path(film), params: { position: -2, duration: 100 }, as: :json
      assert_response :no_content
      assert_empty profile.media_activities

      post media_activity_path(film), params: { position: 95, duration: 100 }, as: :json
      assert_response :no_content
      activity = profile.media_activities.sole
      assert_equal 95, activity.position
      assert_not activity.completed?

      post media_activity_path(film), params: playback_evidence(film, profile: profile, id: "f" * 32, duration: 100, ranges: [[0, 75_000]]).merge(position: 101), as: :json
      assert_response :no_content
      assert_equal 100, activity.reload.position
      assert activity.completed?
      finished_at = activity.completed_at

      post media_activity_path(film), params: { position: 0, duration: 100 }, as: :json
      assert_response :no_content
      assert_equal 0, activity.reload.position
      assert_not activity.completed?
      assert_equal finished_at, activity.completed_at

      post media_activity_path(film), params: { position: 40.days.to_i, duration: 0 }, as: :json
      assert_response :no_content
      assert_equal 30.days.to_i, activity.reload.position
      assert_not activity.completed?
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end

  test "remembers the selected subtitles for each profile when resuming a title" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("melotron-subtitles") do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      film_path = Pathname(directory).join("Horizonte (2025).webm")
      spanish = film_path.sub_ext(".es.vtt")
      english = film_path.sub_ext(".en.vtt")
      film_path.binwrite("test film")
      spanish.write("WEBVTT\n")
      LibraryScan.new.call
      source = MediaSource.new
      film = MediaItem.in_source(source).sole
      selection = MediaFiles.new(film, source).subtitle_preference_key("file-0")
      jose = Profile.create!(name: "José")
      luna = Profile.create!(name: "Luna")

      post sign_in_path, params: { profile_id: jose.id }
      post media_activity_path(film), params: { position: 43, duration: 100 }, as: :json
      progress = jose.media_activities.sole
      patch media_subtitle_preference_path(film), params: { track: selection }, as: :json
      assert_response :no_content
      assert_equal [43.0, progress.played_at], progress.reload.values_at(:position, :played_at)
      post media_activity_path(film), params: { position: 48, duration: 100 }, as: :json

      english.write("WEBVTT\n")
      LibraryScan.new.call
      get media_item_path(film, reproducir: 1)
      assert_select "video[data-resume='48.0'] track[default][src=?]", media_subtitle_path(film, "file-1")
      assert_select "button[data-video-subtitle=?][aria-pressed=true]", selection

      patch media_subtitle_preference_path(film), params: { track: "file-0" }, as: :json
      assert_response :unprocessable_content
      assert_equal selection, progress.reload.subtitle_track

      post sign_in_path, params: { profile_id: luna.id }
      get media_item_path(film, reproducir: 1)
      assert_select "track[default]", count: 0
      assert_empty luna.media_activities
      patch media_subtitle_preference_path(film), params: { track: "off" }, as: :json
      assert_response :no_content
      assert_nil luna.media_activities.sole.played_at
      get media_item_path(film, reproducir: 1)
      assert_select "[data-saved-subtitle=off] button[data-video-subtitle=off][aria-pressed=true]"
      assert_equal selection, progress.reload.subtitle_track

      spanish.delete
      LibraryScan.new.call
      post sign_in_path, params: { profile_id: jose.id }
      get media_item_path(film, reproducir: 1)
      assert_select "track[default]", count: 0
      assert_select "button[data-video-subtitle=off][aria-pressed=true]"
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end
end
