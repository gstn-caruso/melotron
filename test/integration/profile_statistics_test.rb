require "test_helper"
require "tmpdir"

class ProfileStatisticsTest < ActionDispatch::IntegrationTest
  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("stats-source")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @a = Profile.create!(name: "Profile alpha", password: "password-alpha")
    @b = Profile.create!(name: "Profile beta", password: "password-beta")
    @unprotected = Profile.create!(name: "No password")
    @film = media("Alpha film", "movie")
    @track = media("Alpha track", "track", artist: "Alpha artist")
    @other_track = media("PRIVATE B TRACK", "track", artist: "PRIVATE B ARTIST")
    @other_film = media("PRIVATE B FILM", "movie")
    @now = Time.utc(2026, 12, 29, 15)
  end

  teardown do
    FileUtils.rm_rf(@root)
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
  end

  test "dashboard isolates direct access, hides data for an unprotected profile, and does not invent historic time" do
    travel_to @now do
      @a.media_activities.create!(media_item: @film, position: 100, duration: 100, completed: true, completed_at: 1.month.ago)
      @a.media_activities.create!(media_item: media("Manual only", "movie"), manual_watched: true)
      listen(@a, @track, "a", 1.month.ago)
      listen(@a, @track, "b", @now)
      listen(@b, @other_track, "c", @now)
      @b.media_activities.create!(media_item: @other_film, completed: true, completed_at: @now)
      get statistics_profiles_path
      assert_redirected_to sign_in_path

      login(@a, "password-alpha")
      get profiles_path
      assert_select "a[href=?]", statistics_profiles_path
      get statistics_profiles_path, params: { profile_id: @b.id }
      assert_response :success
      assert_equal "no-store", response.headers["Cache-Control"]
      assert_select "#completed-movies", text: "1"
      assert_select "#top-tracks", text: /Alpha track/
      assert_select "#top-artists", text: /Alpha artist/
      assert_select "#measured-listening", text: "Sin datos"
      assert_select "#measured-watching", text: "Sin datos"
      refute_includes response.body, "PRIVATE B TRACK"
      refute_includes response.body, "PRIVATE B ARTIST"
      refute_includes response.body, "PRIVATE B FILM"
      refute_includes response.body, "Manual only"

      login(@b, "password-beta")
      get statistics_profiles_path, params: { profile_id: @a.id }
      assert_response :success
      assert_select "#top-tracks", text: /PRIVATE B TRACK/
      refute_includes response.body, "Alpha track"

      login(@unprotected)
      get statistics_profiles_path
      assert_redirected_to profiles_path
      follow_redirect!
      assert_match(/contraseña/i, response.body)
    end
  end

  test "cumulative measurements count only once per playback month and active profile" do
    travel_to @now do
      login(@a, "password-alpha")
      marker = { id: "a" * 32, months: { "2026-12-01" => 2000 } }
      payload = { position: 50, duration: 100, playback_profile_id: @a.id, playback_consumption: marker }
      post media_activity_path(@film), params: payload, as: :json
      assert_response :no_content
      post media_activity_path(@film), params: payload, as: :json
      assert_response :no_content
      marker[:months]["2026-12-01"] = 3500
      post media_activity_path(@film), params: payload, as: :json
      assert_response :no_content
      marker[:months]["2026-12-01"] = 3000
      post media_activity_path(@film), params: payload, as: :json
      assert_response :no_content
      assert_equal 3500, PlaybackConsumption.sum(:milliseconds)
      assert_equal 1, PlaybackConsumption.count
      marker[:months]["2026-12-01"] = 2000
      post media_activity_path(@track), params: payload, as: :json
      assert_response :no_content
      get statistics_profiles_path
      assert_select "#measured-listening", text: "0 h 0 min 2 s"
      assert_select "#measured-watching", text: "0 h 0 min 3 s"
      assert_select "table meter", count: 2

      login(@b, "password-beta")
      post media_activity_path(@film), params: payload, as: :json
      assert_response :forbidden
      assert_empty @b.media_activities
      get statistics_profiles_path
      assert_select "#measured-listening", text: "Sin datos"
      assert_select "#measured-watching", text: "Sin datos"
      assert_equal 5500, PlaybackConsumption.sum(:milliseconds)
    end
  end

  test "progress without consumption still rejects an explicitly stale playback profile" do
    login(@a, "password-alpha")
    payload = { position: 37, duration: 100, playback_profile_id: @a.id }
    post media_activity_path(@film), params: payload, as: :json
    assert_response :no_content
    assert_equal 37, @a.media_activities.find_by!(media_item: @film).position

    login(@b, "password-beta")
    assert_no_difference -> { @b.media_activities.count } do
      post media_activity_path(@film), params: payload, as: :json
      assert_response :forbidden
    end

    existing = @b.media_activities.create!(media_item: @film, position: 12, duration: 100)
    post media_activity_path(@film), params: payload.merge(position: 100, completed: true), as: :json
    assert_response :forbidden
    assert_equal 12, existing.reload.position
    refute existing.completed?
    assert_equal 37, @a.media_activities.find_by!(media_item: @film).position

    post media_activity_path(@film), params: payload.merge(playback_profile_id: nil), as: :json
    assert_response :forbidden
    post media_activity_path(@film), params: payload.except(:playback_profile_id), as: :json
    assert_response :no_content
    assert_equal 37, existing.reload.position
    post media_activity_path(@film), params: payload.merge(playback_profile_id: @b.id, position: 42), as: :json
    assert_response :no_content
    assert_equal 42, existing.reload.position
  end

  test "invalid measurements and stale video progress cannot fabricate or alter time" do
    travel_to @now do
      login(@a, "password-alpha")
      payload = { position: 50, duration: 100, playback_profile_id: @a.id }
      ["invalid", { id: "a" * 32, months: { "2020-01-01" => 1000 } },
        { id: "a" * 32, months: { "2026-12-01" => -1 } }].each do |invalid|
        post media_activity_path(@film), params: payload.merge(playback_consumption: invalid), as: :json
        assert_response :unprocessable_content
      end
      assert_empty @a.media_activities
      activity = @a.media_activities.create!(media_item: @film, progress_revision: 1)
      post media_activity_path(@film), params: payload.merge(progress_revision: 0,
        playback_consumption: { id: "a" * 32, months: { "2026-12-01" => 2000 } }), as: :json
      assert_response :no_content
      assert_empty activity.playback_consumptions
    end
  end

  test "sessions opened before a password was set must verify the password" do
    login(@unprotected)
    other_session = open_session
    other_session.post sign_in_path, params: { profile_id: @unprotected.id }
    patch password_profiles_path, params: { password: "new-password" }
    assert_redirected_to profiles_path
    get statistics_profiles_path
    assert_redirected_to sign_in_path(perfil: @unprotected.id)
    login(@unprotected, "new-password")
    get statistics_profiles_path
    assert_response :success
    other_session.get statistics_profiles_path
    other_session.assert_redirected_to sign_in_path(perfil: @unprotected.id)
    other_session.post sign_in_path, params: { profile_id: @unprotected.id, password: "new-password" }
    other_session.get statistics_profiles_path
    other_session.assert_response :success

    @unprotected.reload.update!(password: "changed-password")
    get statistics_profiles_path
    assert_redirected_to sign_in_path(perfil: @unprotected.id)
    other_session.get statistics_profiles_path
    other_session.assert_redirected_to sign_in_path(perfil: @unprotected.id)
    login(@unprotected, "changed-password")
    get statistics_profiles_path
    assert_response :success
  end

  private

  def media(title, kind, artist: nil)
    MediaItem.create!(source_key: @source.key, kind: kind, title: title, artist: artist,
      category: kind == "track" ? "Música" : "Películas", relative_path: "#{title}.mp4",
      search_text: title, byte_size: 1, file_modified_at: Time.current, scan_token: "test")
  end

  def login(profile, password = nil)
    post sign_in_path, params: { profile_id: profile.id, password: password }
    assert_redirected_to catalog_home_path
  end

  def listen(profile, item, id, date)
    activity = profile.media_activities.find_or_create_by!(media_item: item)
    activity.track_listens.create!(playback_id: id * 32, created_at: date)
  end
end
