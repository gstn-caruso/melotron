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

  test "the movie home is cinematic and remains text-only if no artwork is cached" do
    get catalog_home_path
    assert_response :success
    assert_select "[data-site-page].cinema-page"
    assert_select ".hero.cinema-hero.cinema-hero-text"
    assert_select ".hero img", count: 0
    assert_select "#home-feature-play[href=?]", media_item_path(@film, reproducir: 1)
    assert_select "#home-feature-details[href=?]", media_item_path(@film)
  end

  test "the movie home uses an existing poster without generating a backdrop" do
    path = CommercialPosters.destination(@film)
    FileUtils.mkdir_p(path.dirname)
    File.binwrite("#{path}.png", "synthetic poster")
    get catalog_home_path
    assert_select ".hero.cinema-hero.cinema-hero-poster"
    assert_select ".hero img[src=?]", media_art_path(@film, poster: 1), count: 1
    assert_select ".hero img", count: 1
  end

  test "cached backdrop is the fallback without a poster and its endpoint cannot extract new frames" do
    path = MediaFiles.new(@film).send(:artifact_path, "backdrop.webp")
    begin
      get media_art_path(@film, fondo: 1, cache: 1)
      assert_response :not_found
      assert_not File.exist?(path)
      assert_not File.exist?("#{path}.lock")
      FileUtils.mkdir_p(path.dirname)
      File.binwrite(path, "RIFF" + "\x04\x00\x00\x00" + "WEBP")
      get catalog_home_path
      assert_select ".hero.cinema-hero-backdrop img[src=?]", media_art_path(@film, fondo: 1, cache: 1), count: 1
      get media_art_path(@film, fondo: 1, cache: 1)
      assert_response :success
      assert_equal "image/webp", response.media_type
      assert_equal File.binread(path), response.body.b
      poster = CommercialPosters.destination(@film)
      FileUtils.mkdir_p(poster.dirname)
      File.binwrite("#{poster}.png", "synthetic poster")
      get catalog_home_path
      assert_select ".hero.cinema-hero-poster img[src=?]", media_art_path(@film, poster: 1), count: 1
      assert_select ".hero img", count: 1
      get browse_path(tipo: "movies")
      assert_select ".hero.cinema-hero-poster img[src=?]", media_art_path(@film, poster: 1), count: 1
    ensure
      FileUtils.rm_f(path)
    end
  end

  test "screen favorites are hidden until the current profile saves a title and Turbo hides them again" do
    profile = Profile.find_by!(name: "Cine")
    other = Profile.create!(name: "Otro perfil")
    other.media_activities.create!(media_item: @film, favorite: true)
    %w[movies series].each do |tab|
      get browse_path(tipo: tab)
      assert_select "section[data-browse-favorites=?][hidden]", tab
      assert_select "[data-browse-favorites] .media-card", count: 0
    end
    get favorites_path
    assert_select ".empty-state h2"
    headers = { "Accept" => Mime[:turbo_stream].to_s }
    post favorite_media_path(@film), params: { favorite: true, tab: "movies" }, headers: headers
    assert_select "turbo-stream[target^=browse-favorites-#{profile.id}-movies] template section:not([hidden]) .card-title", text: "Faro"
    get browse_path(tipo: "movies")
    assert_select "[data-browse-favorites]:not([hidden]) .card-title", text: "Faro", count: 1
    post favorite_media_path(@film), params: { favorite: false, tab: "movies" }, headers: headers
    assert_select "turbo-stream[target^=browse-favorites-#{profile.id}-movies] template section[hidden]"
    assert_select "turbo-stream[target^=browse-favorites-#{profile.id}-movies] template .media-card", count: 0
  end

  test "screen landing presents finite genre rows and links to the complete sortable catalog" do
    @film.update!(genres: ["Drama"])
    13.times { |index| item("movie", "Películas", "Faro #{index}").update!(genres: ["Drama"]) }
    get browse_path(tipo: "movies"), headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select ".hero #browse-feature-title"
    assert_select "#browse-genre-shelf-0-title", text: "Drama"
    assert_select "section[aria-labelledby=browse-genre-shelf-0-title] .shelf-row .media-card", count: 12
    assert_select "section[aria-labelledby=browse-result-0-title] .shelf-row .media-card", count: 12
    assert_select "#browse-result-0-all[href=?]", browse_path(tipo: "movies", vista: "all")
    get browse_path(tipo: "movies", vista: "all")
    assert_select ".catalog-section .media-grid .media-card", count: 14
    assert_select ".hero", count: 0
    get browse_path(tipo: "movies", categoria: "Drama"), headers: { "Accept-Language" => "es" }
    assert_select ".catalog-section .media-grid .media-card", count: 14
  end

  test "only film and series browse and details use cinema mode" do
    [browse_path(tipo: "movies"), browse_path(tipo: "series"), media_item_path(@film), media_collection_path(@series)].each do |path|
      get path
      assert_response :success
      assert_select "[data-site-page].cinema-page", count: 1
    end
    [browse_path(tipo: "music"), media_item_path(@track)].each do |path|
      get path
      assert_response :success
      assert_select "[data-site-page].cinema-page", count: 0
    end
  end

  private

  def item(kind, category, title)
    MediaItem.create!(source_key: @source.key, kind: kind, category: category, relative_path: "#{category}/#{title}.mp4",
      title: title, search_text: MediaText.normalize(title), byte_size: 1, file_modified_at: Time.current, available: true, scan_token: "test")
  end
end
