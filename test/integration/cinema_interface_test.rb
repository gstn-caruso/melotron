require "test_helper"
require "tmpdir"

class CinemaInterfaceTest < ActionDispatch::IntegrationTest
  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("cinema-interface")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @film = item("movie", "Películas", "Faro")
    @series = MediaCollection.create!(source_key: @source.key, kind: "series", category: "Series", relative_path: "Series/Órbita", title: "Órbita", search_text: "orbita", available: true, scan_token: "test")
    @track = item("track", "Música", "Tema")
    post sign_in_path, params: { profile_id: Profile.create!(name: "Cine").id }
  end

  teardown do
    FileUtils.rm_rf(@root)
    FileUtils.rm_rf(Rails.root.join("storage", "posters", @source.key))
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
  end

  test "cinema home and browse show real catalog rows without a forced individual feature" do
    poster = CommercialPosters.destination(@film)
    FileUtils.mkdir_p(poster.dirname)
    File.binwrite("#{poster}.png", "synthetic poster")
    path = MediaFiles.new(@film).send(:artifact_path, "backdrop.webp")
    FileUtils.mkdir_p(path.dirname)
    File.binwrite(path, "RIFF" + "\x04\x00\x00\x00" + "WEBP")
    begin
      [catalog_home_path, browse_path(tipo: "movies"), browse_path(tipo: "series")].each do |route|
        get route
        assert_response :success
        assert_select "[data-site-page].cinema-page"
        assert_select ".hero, #featured-title, #browse-feature-title", count: 0
        assert_select "img[src*='fondo=1']", count: 0
        assert_select ".media-grid[data-remote-grid] .media-card"
        assert_select "[data-shelf], [data-shelf-row], [data-scroll], .shelf-row, .shelf-arrow", count: 0
      end
      get browse_path(tipo: "movies")
      assert_select ".media-movie img[src=?]", media_art_path(@film, poster: 1)
    ensure
      FileUtils.rm_f(path)
    end
  end

  test "the cinematic home keeps its accessible title and continue shelf without a visible heading block" do
    Profile.find_by!(name: "Cine").media_activities.create!(media_item: @film, position: 24, duration: 120, played_at: Time.current)
    get catalog_home_path, headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select "title", text: "Inicio · Melotron"
    assert_select "main h1.sr-only", text: "Inicio", count: 1
    assert_select ".cinema-library-heading", count: 0
    assert_select '.topbar a.cinema-brand[aria-current="page"]', text: "Melotron", count: 1
    assert_select '.topbar a[href=?][aria-label="Melotron, ir a Inicio"]', catalog_home_path, count: 1, text: "Melotron"
    assert_select '.topbar a[href^=?]', legacy_browse_path, count: 0
    assert_select '#nav-browse', count: 0
    assert_select '.topbar a[href=?] svg', catalog_search_path(anchor: "catalog-search"), count: 1
    assert_select '#continue-title', text: "Seguí viendo"
    assert_select '[aria-labelledby="continue-title"] .media-card[href=?]', media_item_path(@film)

    get browse_path(tipo: "movies"), headers: { "Accept-Language" => "es" }
    assert_select "h1.sr-only", text: "Películas"
    assert_select '.main-nav a[aria-current="page"]', text: "Películas", count: 1
    @film.update!(genres: ["Drama"])
    get browse_path(tipo: "movies", categoria: "Drama"), headers: { "Accept-Language" => "es" }
    assert_select "h1.cinema-browse-title:not(.sr-only)", text: "Drama"
  end

  test "browser and installed app use the native safe viewport without opting into an obscured edge" do
    [catalog_home_path, browse_path(tipo: "movies"), media_item_path(@film),
      media_collection_path(@series), browse_path(tipo: "music"), media_item_path(@track)].each do |path|
      get path
      assert_response :success
      assert_select 'meta[name=viewport]', count: 1 do |elements|
        assert_equal "width=device-width, initial-scale=1, viewport-fit=auto", elements.first["content"]
      end
    end

    get pwa_manifest_path
    assert_response :success
    assert_equal "standalone", JSON.parse(response.body).fetch("display")
  end

  test "catalogue, profile, playback and installed app share the same neutral page color" do
    [catalog_home_path, browse_path(tipo: "music"), media_item_path(@film, reproducir: 1),
      profiles_path].each do |path|
      get path
      assert_response :success
      assert_select "meta[name=theme-color][content='#141414']", count: 1
    end

    get root_path
    assert_response :success
    assert_select "meta[name=theme-color][content='#141414']", count: 1

    get pwa_manifest_path
    assert_response :success
    manifest = JSON.parse(response.body)
    assert_equal "#141414", manifest.fetch("background_color")
    assert_equal "#141414", manifest.fetch("theme_color")

    get "/sin-conexion"
    assert_response :success
    assert_includes response.body, "background: #141414"
  end

  test "cache-only image endpoint remains safe for old clients" do
    path = MediaFiles.new(@film).send(:artifact_path, "backdrop.webp")
    get media_art_path(@film, fondo: 1, cache: 1)
    assert_response :not_found
    assert_not File.exist?(path)
    assert_not File.exist?("#{path}.lock")
  end

  test "personal rows are absent from category and home screens while saved favorites remain available" do
    profile = Profile.find_by!(name: "Cine")
    other = Profile.create!(name: "Otro perfil")
    other.media_activities.create!(media_item: @film, favorite: true)
    %w[movies series].each do |tab|
      get browse_path(tipo: tab)
      assert_select "section[data-browse-favorites=?]", tab, count: 0
      assert_select "[data-browse-favorites] .media-card", count: 0
    end
    get catalog_home_path
    assert_select "#home-favorites-title", count: 0
    get favorites_path
    assert_select ".empty-state h2"
    headers = { "Accept" => Mime[:turbo_stream].to_s }
    post favorite_media_path(@film), params: { favorite: true, tab: "movies" }, headers: headers
    assert_select "turbo-stream[target^=browse-favorites-#{profile.id}-movies] template section:not([hidden]) .card-title", text: "Faro"
    get browse_path(tipo: "movies")
    assert_select "[data-browse-favorites]", count: 0
    assert_select ".media-card[href=?] .card-image > .card-favorite-indicator", media_item_path(@film), count: 1
    assert_select ".media-card .card-heading > .card-favorite-indicator", count: 0
    assert_select ".media-card[href=?] .card-title", media_item_path(@film), text: "Faro"
    get catalog_home_path
    assert_select "#home-favorites-title, #picks-title, .weekly-catalog", count: 0
    get favorites_path
    assert_select ".media-card .card-title", text: "Faro", count: 1
    post favorite_media_path(@film), params: { favorite: false, tab: "movies" }, headers: headers
    assert_select "turbo-stream[target^=browse-favorites-#{profile.id}-movies] template section[hidden]"
    assert_select "turbo-stream[target^=browse-favorites-#{profile.id}-movies] template .media-card", count: 0
  end

  test "screen landing presents finite genre rows and links to the complete sortable catalog" do
    @film.update!(genres: ["Drama"])
    13.times { |index| item("movie", "Películas", "Faro #{index}").update!(genres: ["Drama"]) }
    get browse_path(tipo: "movies"), headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select ".hero", count: 0
    assert_select "#browse-genre-shelf-0-title", text: "Drama"
    assert_select "section[aria-labelledby=browse-genre-shelf-0-title] .media-grid[data-remote-grid] .media-card", count: 12
    assert_select "section[aria-labelledby=browse-result-0-title] .media-grid[data-remote-grid] .media-card", count: 12
    assert_select "#browse-result-0-all[href=?]", browse_path(tipo: "movies", vista: "all")
    get browse_path(tipo: "movies", vista: "all")
    assert_select ".catalog-section .media-grid .media-card", count: 14
    assert_select ".hero", count: 0
    get browse_path(tipo: "movies", categoria: "Drama"), headers: { "Accept-Language" => "es" }
    assert_select ".catalog-section .media-grid .media-card", count: 14
  end

  test "all details share the catalog surface while music browse keeps its own content style" do
    [browse_path(tipo: "movies"), browse_path(tipo: "series"), media_item_path(@film), media_collection_path(@series), media_item_path(@track)].each do |path|
      get path
      assert_response :success
      assert_select "[data-site-page].cinema-page", count: 1
    end
    [browse_path(tipo: "music")].each do |path|
      get path
      assert_response :success
      assert_select "[data-site-page].cinema-page", count: 0
    end
  end

  test "music and documentary cards share the catalog surface without changing playback layout" do
    documentary = item("video", "Documentales", "El mundo de cerca")
    get catalog_home_path
    assert_select "[data-site-page].catalog-surface.cinema-page .media-video[href=?]", media_item_path(documentary)
    assert_select ".media-video[href=?] .card-action", media_item_path(documentary), count: 0

    get browse_path(tipo: "movies")
    assert_select "[data-site-page].catalog-surface.cinema-page .media-movie"
    assert_select ".media-movie .card-action", count: 0

    get browse_path(tipo: "music")
    assert_select "[data-site-page].catalog-surface:not(.cinema-page) .media-track"
    assert_select ".media-track .card-action", count: 0

    get browse_path(tipo: "series")
    assert_select ".media-series .card-action", count: 0

    get media_item_path(@track)
    assert_select "[data-site-page].catalog-detail-page.catalog-surface", count: 1
  end

  private

  def item(kind, category, title)
    MediaItem.create!(source_key: @source.key, kind: kind, category: category, relative_path: "#{category}/#{title}.mp4",
      title: title, search_text: MediaText.normalize(title), byte_size: 1, file_modified_at: Time.current, available: true, scan_token: "test")
  end
end
