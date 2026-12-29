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

  test "cached backdrop takes precedence and its endpoint cannot extract new frames" do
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
    ensure
      FileUtils.rm_f(path)
    end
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
