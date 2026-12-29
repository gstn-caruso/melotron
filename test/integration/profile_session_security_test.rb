require "test_helper"
require "tmpdir"

class ProfileSessionSecurityTest < ActionDispatch::IntegrationTest
  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("profile-session-security")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @profile = Profile.create!(name: "Shared viewer")
    @movie = MediaItem.create!(source_key: @source.key, kind: "movie", category: "Películas",
      title: "Synthetic movie", relative_path: "Películas/Synthetic movie.mp4", search_text: "synthetic movie",
      byte_size: 1, file_modified_at: Time.current, scan_token: "test")
    @profile.media_activities.create!(media_item: @movie, played_at: Time.current, favorite: true, position: 12, duration: 100)
    @collection = @profile.personal_collections.create!(name: "Private collection")
    @playlist = @profile.music_playlists.create!(source_key: @source.key, title: "Private playlist")
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
    FileUtils.remove_entry(@root)
  end

  test "password enrollment revokes other sessions for every private endpoint and mutation" do
    post sign_in_path, params: { profile_id: @profile.id }
    old_clients = Array.new(7) do
      open_session.tap { |client| client.post sign_in_path, params: { profile_id: @profile.id } }
    end
    old_clients.first.get history_path
    old_clients.first.assert_response :success

    patch password_profiles_path, params: { password: "synthetic-new-password" }
    assert_redirected_to profiles_path
    [history_path, personal_collection_path(@collection), export_music_playlist_path(@playlist)].each_with_index do |path, index|
      old_clients[index].get path
      old_clients[index].assert_redirected_to sign_in_path(perfil: @profile.id)
    end
    old_clients[3].post favorite_media_path(@movie), params: { favorite: false }
    old_clients[3].assert_redirected_to sign_in_path(perfil: @profile.id)
    assert @profile.media_activities.find_by!(media_item: @movie).favorite?

    old_clients[4].delete personal_collection_path(@collection)
    old_clients[4].assert_redirected_to sign_in_path(perfil: @profile.id)
    assert PersonalCollection.exists?(@collection.id)
    old_clients[5].post media_activity_path(@movie), params: { position: 99, duration: 100 }, as: :json
    old_clients[5].assert_response :unauthorized
    assert_equal 12, @profile.media_activities.find_by!(media_item: @movie).position
    old_clients[6].patch media_watch_activity_path(@movie), params: { operation: "watched" },
      headers: { "Accept" => "text/vnd.turbo-stream.html" }
    old_clients[6].assert_response :see_other
    old_clients[6].assert_redirected_to sign_in_path(perfil: @profile.id)
    assert_nil @profile.media_activities.find_by!(media_item: @movie).manual_watched
    old_clients[0].get history_path
    old_clients[0].assert_redirected_to sign_in_path
    old_clients[0].post sign_in_path, params: { profile_id: @profile.id, password: "synthetic-new-password" }
    old_clients[0].get history_path
    old_clients[0].assert_response :success
    get statistics_profiles_path
    assert_response :success
  end

  test "changing an operator provisioned password invalidates already authenticated sessions" do
    @profile.update!(password: "synthetic-initial-password")
    post sign_in_path, params: { profile_id: @profile.id, password: "synthetic-initial-password" }
    client = open_session
    client.post sign_in_path, params: { profile_id: @profile.id, password: "synthetic-initial-password" }
    client.get personal_collection_path(@collection)
    client.assert_response :success

    @profile.update!(password: "synthetic-operator-password")
    get history_path
    assert_redirected_to sign_in_path(perfil: @profile.id)
    client.patch personal_collection_path(@collection), params: { personal_collection: { name: "Changed" } }
    client.assert_redirected_to sign_in_path(perfil: @profile.id)
    assert_equal "Private collection", @collection.reload.name
  end

  test "password-protected registration starts a verified session for the new user" do
    post sign_up_path, params: { profile: { name: "New viewer", avatar: "fox", password: "synthetic-password" } }
    assert_redirected_to catalog_home_path
    get statistics_profiles_path
    assert_response :success
  end
end
