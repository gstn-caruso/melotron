require "test_helper"

class StremioTest < ActionDispatch::IntegrationTest
  test "external catalog is empty by default and requires sign-in; non-admin cannot install addons" do
    get "/stremio"
    assert_redirected_to sign_in_path
    profile = Profile.create!(name: "Stremio viewer")
    post sign_in_path, params: { profile_id: profile.id }
    get "/stremio"
    assert_response :success
    assert_select "#stremio-empty"
    assert_select "#nav-stremio[aria-current=page]"
    get "/administracion/stremio"
    assert_response :forbidden
  end
end

class StremioAdministrationTest < ActionDispatch::IntegrationTest
  setup do
    @previous_admins = ENV["MELOTRON_ADMIN_PROFILE_IDS"]
    @admin = Profile.create!(name: "Stremio admin", password: "synthetic-pass")
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @admin.id.to_s
    post sign_in_path, params: { profile_id: @admin.id, password: "synthetic-pass" }
  end
  teardown { ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @previous_admins }

  test "administrator can authorize and disable an addon; unauthorized enable rejected" do
    attributes = { name: "Fixture", manifest_url: "https://addon.example.org/manifest.json", video_origin: "https://video.example.org", enabled: "1" }
    assert_no_difference "StremioAddon.count" do
      post administration_stremio_path, params: { stremio_addon: attributes }
      assert_response :unprocessable_entity
    end
    assert_difference "StremioAddon.count" do
      post administration_stremio_path, params: { stremio_addon: attributes.merge(authorized: "1") }
      assert_redirected_to administration_stremio_path
    end
    addon = StremioAddon.find_by!(name: "Fixture")
    get stremio_path
    assert_select "a[href='#{stremio_path(addon: addon.id)}']", text: "Fixture"
    patch administration_stremio_addon_path(addon), params: { stremio_addon: attributes.merge(authorized: "1", enabled: "0") }
    assert_redirected_to administration_stremio_path
    get stremio_path
    assert_select "#stremio-empty"
    get stremio_path(addon: addon.id)
    assert_response :not_found
  end
end

class StremioLocalPriorityTest < ActionDispatch::IntegrationTest
  test "direct external detail prefers an existing local movie without any addon request" do
    addon = StremioAddon.create!(name: "Fixture", manifest_url: "https://addon.example.org/manifest.json", enabled: true, authorized: true)
    profile = Profile.create!(name: "Fixture viewer")
    movie = MediaItem.create!(source_key: MediaSource.new.key, kind: "movie", category: "Películas",
      relative_path: "Synthetic.mp4", title: "Synthetic", imdb_id: "tt1234567", available: true, search_text: "synthetic", byte_size: 10, file_modified_at: Time.current, scan_token: "fixture")
    post sign_in_path, params: { profile_id: profile.id }
    get stremio_title_path(addon.id, "movie", "tt1234567")
    assert_redirected_to media_item_path(movie)
  end
end

class StremioPlaybackTest < ActionDispatch::IntegrationTest
  class FixtureTransport
    def public_origin?(origin) = origin == "https://video.example.org"

    def get(uri)
      if uri.host == "streams.example.org" && uri.path == "/manifest.json"
        return { "id" => "stream.fixture", "name" => "Streams", "types" => ["series"], "resources" => ["stream"] }
      end
      case uri.path
      when "/manifest.json"
        { "id" => "synthetic.addon", "name" => "Synthetic", "types" => ["series"], "resources" => %w[catalog meta stream],
          "catalogs" => [{"id" => "demo", "type" => "series", "name" => "Demo"}] }
      when "/catalog/series/demo.json"
        { "metas" => [{"type" => "series", "id" => "tt1234567", "name" => "Synthetic series"}] }
      when "/meta/series/tt1234567.json"
        { "meta" => {"type" => "series", "id" => "tt1234567", "name" => "Synthetic series",
          "description" => "<script>bad()</script>", "videos" => [{"id" => "tt1234567:1:1", "title" => "Episode 1"}] } }
      when "/stream/series/tt1234567:1:1.json"
        { "streams" => [{"url" => "https://video.example.org/fixture.mp4", "name" => "Synthetic video"},
          {"url" => "https://untrusted.example.org/fixture.mp4"}, {"externalUrl" => "https://video.example.org/fixture"},
          {"infoHash" => "abc"}] }
      else
        raise StremioTransport::Unavailable
      end
    end
  end

  test "a stream-only addon uses separately authorized Cinemeta metadata and never activates it implicitly" do
    previous = Rails.configuration.x.stremio_transport
    Rails.configuration.x.stremio_transport = FixtureTransport.new
    addon = StremioAddon.create!(name: "Stream fixture", manifest_url: "https://streams.example.org/manifest.json",
      video_origin: "https://video.example.org", enabled: true, authorized: true)
    metadata = StremioAddon.create!(name: "Cinemeta", manifest_url: "https://v3-cinemeta.strem.io/manifest.json", authorized: true)
    profile = Profile.create!(name: "Viewer fixture")
    post sign_in_path, params: { profile_id: profile.id }
    get stremio_title_path(addon.id, "series", "tt1234567")
    assert_response :success
    assert_select "h1", text: "tt1234567"
    assert_select "option[value='tt1234567:1:1']", count: 0
    metadata.update!(enabled: true)
    get stremio_title_path(addon.id, "series", "tt1234567")
    assert_response :success
    assert_select "h1", text: "Synthetic series"
    assert_select "option[value='tt1234567:1:1']", text: "Episode 1"
  ensure
    Rails.configuration.x.stremio_transport = previous
  end

  test "signed-in browsing and explicit source selection never download or create catalog entries" do
    previous = Rails.configuration.x.stremio_transport
    Rails.configuration.x.stremio_transport = FixtureTransport.new
    addon = StremioAddon.create!(name: "Synthetic fixture", manifest_url: "https://addon.example.org/manifest.json",
      video_origin: "https://video.example.org", enabled: true, authorized: true)
    profile = Profile.create!(name: "Synthetic viewer")
    post sign_in_path, params: { profile_id: profile.id }
    assert_no_difference ["MediaItem.count", "CatalogGroup.count", "MediaActivity.count"] do
      get stremio_path(addon: addon.id, catalogo: "series:demo")
      assert_response :success
      assert_select ".media-card", text: /Synthetic series/
      get stremio_title_path(addon.id, "series", "tt1234567")
      assert_response :success
      assert_select "h1", text: "Synthetic series"
      assert_select "option[value='tt1234567:1:1']", text: "Episode 1"
      assert_select "video, button[data-tv-stream]", count: 0
      refute_includes response.body, "<script>bad()</script>"
      get stremio_title_path(addon.id, "series", "tt1234567", fuente: addon.id, episodio: "tt1234567:1:1")
      assert_response :success
      assert_select "video[preload=none][crossorigin=anonymous]:not([src])"
      assert_select "button[data-tv-stream='https://video.example.org/fixture.mp4']", count: 1
      assert_select "button[data-tv-stream]", count: 1
      assert_includes response.headers["Content-Security-Policy"], "media-src 'self' https://video.example.org"
      assert_equal "no-referrer", response.headers["Referrer-Policy"]
      get stremio_title_path(addon.id, "series", "tt1234567", fuente: addon.id, episodio: "tt1234568:1:1")
      assert_response :not_found
    end
  ensure
    Rails.configuration.x.stremio_transport = previous
  end
end
