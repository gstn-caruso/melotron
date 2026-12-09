require "test_helper"

class LastfmCredentialsTest < ActionDispatch::IntegrationTest
  test "saves encrypted credentials and authorizes with the current profile's key" do
    first_profile = Profile.create!(name: "Valeria", password: "test-password-first")
    second_profile = Profile.create!(name: "Martín", password: "test-password-second")
    first_key = "sample-lastfm-key-valeria"
    first_secret = "sample-lastfm-secret-valeria"
    second_key = "sample-lastfm-key-martin"

    patch lastfm_credentials_profiles_path, params: { lastfm: { api_key: first_key } }
    assert_redirected_to sign_in_path

    post sign_in_path, params: { name: first_profile.name, password: "test-password-first" }
    patch lastfm_credentials_profiles_path, params: { lastfm: { api_key: first_key, api_secret: first_secret } }
    assert_response :see_other
    assert_equal first_key, first_profile.reload.lastfm_api_key
    assert_equal first_secret, first_profile.lastfm_api_secret
    assert_not_includes first_profile.ciphertext_for(:lastfm_api_key), first_key
    assert_not_includes first_profile.ciphertext_for(:lastfm_api_secret), first_secret

    get profiles_path
    assert_select "input[name='lastfm[api_key]'][type=password]"
    assert_not_includes response.body, first_key
    assert_not_includes response.body, first_secret

    other = open_session
    other.post sign_in_path, params: { name: second_profile.name, password: "test-password-second" }
    other.patch lastfm_credentials_profiles_path, params: { lastfm: { api_key: second_key } }
    other.assert_response :see_other
    assert_equal second_key, second_profile.reload.lastfm_api_key
    assert_nil second_profile.lastfm_api_secret
    other.post authorize_lastfm_profiles_path
    other.assert_redirected_to profiles_path

    post authorize_lastfm_profiles_path
    authorization_url = response.location
    query = URI.decode_www_form(URI(authorization_url).query).to_h
    assert_equal first_key, query["api_key"]
    assert_not_includes authorization_url, first_secret

    patch lastfm_credentials_profiles_path, params: { lastfm: { api_key: "new-valeria-key" } }
    assert_nil first_profile.reload.lastfm_api_secret

    post disconnect_profiles_path, params: { service: "lastfm" }
    assert_nil first_profile.reload.lastfm_api_key
    assert_equal second_key, second_profile.reload.lastfm_api_key
  end

  test "uses the saved key and secret in Last.fm requests" do
    profile = Profile.create!(name: "Joaquín", password: "test-password-joaquin",
      lastfm_api_key: "joaquin-test-key", lastfm_api_secret: "joaquin-test-secret")
    service = ProfileSources.new(profile)
    queries = []
    service.define_singleton_method(:download) do |uri|
      query = URI.decode_www_form(uri.query).to_h
      queries << query
      if query["method"] == "auth.getSession"
        { session: { name: "joaquin-fm" } }.to_json
      else
        { topartists: { artist: [{ name: "Soda Stereo" }] } }.to_json
      end
    end

    service.authenticate_lastfm("test-token")

    signature = Digest::MD5.hexdigest("api_keyjoaquin-test-keymethodauth.getSessiontokentest-tokenjoaquin-test-secret")
    assert_equal %w[auth.getSession user.getTopArtists], queries.map { |query| query.fetch("method") }
    assert_equal ["joaquin-test-key", "joaquin-test-key"], queries.map { |query| query.fetch("api_key") }
    assert_equal signature, queries.first.fetch("api_sig")
    assert_equal "joaquin-fm", profile.lastfm_name
    assert_equal ["Soda Stereo"], profile.lastfm_artists
  end
end
