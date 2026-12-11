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

  test "keeps reviews private to the profile and available during a rewatch" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("melotron-review") do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      File.binwrite(File.join(directory, "Película (2025).webm"), "test film")
      LibraryScan.new.call
      film = MediaItem.in_source(MediaSource.new).sole
      jose = Profile.create!(name: "José")
      luna = Profile.create!(name: "Luna")

      post sign_in_path, params: { profile_id: jose.id }
      fields = { review: { rating: "4.5", body: "La volvería a ver.", spoilers: "1" } }
      patch save_film_review_path(film), params: fields
      assert_empty jose.media_activities
      post media_activity_path(film), params: { position: 100, duration: 100, completed: true }, as: :json
      assert_response :no_content
      patch save_film_review_path(film), params: fields
      assert_equal [4.5, "La volvería a ver.", true], jose.media_activities.sole.values_at(:rating, :review, :review_spoilers)

      post media_activity_path(film), params: { position: 10, duration: 100 }, as: :json
      assert_not jose.media_activities.sole.completed?
      assert jose.media_activities.sole.completed_at
      get media_item_path(film)
      assert_select "#resena textarea", text: /La volvería a ver/

      post sign_in_path, params: { profile_id: luna.id }
      get media_item_path(film)
      assert_select "#resena textarea", count: 0
      assert_empty luna.media_activities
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
