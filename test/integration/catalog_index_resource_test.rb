require "test_helper"
require "tmpdir"

class CatalogIndexResourceTest < ActionDispatch::IntegrationTest
  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("catalog-index-resource")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    %w[Películas/Cine.mp4 Series/U/S01E01.mp4 Música/Artista/Disco/01.mp3].each do |relative|
      path = Pathname(@root).join(relative)
      path.dirname.mkpath
      path.write("synthetic")
    end
    LibraryScan.new(@source).call
    @profile = Profile.create!(name: "Resource fixture")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    FileUtils.rm_rf(@root)
  end

  test "global index stays home and each category is an index filter rather than an explorar link" do
    assert_equal "/inicio", catalog_home_path
    assert_equal "/inicio?tipo=movies", browse_path(tipo: "movies")
    assert_equal "/inicio?tipo=music", Rails.application.routes.url_helpers.browse_path(tipo: "music")

    get catalog_home_path
    assert_response :success
    assert_select "main.page-home", count: 1
    assert_select ".topbar a.cinema-brand[aria-current=page][href='/inicio']", count: 1
    assert_select ".main-nav a[href^='/explorar']", count: 0
    get browse_path(tipo: "movies")
    assert_response :success
    assert_select "main.page-home", count: 0
    assert_select ".main-nav a[aria-current=page]", count: 1, text: "Películas"
    assert_select "form.catalog-native-filter[action='/inicio']", minimum: 1
    assert_select "form.catalog-native-filter input[name=tipo][value=movies]", minimum: 1
    assert_select ".media-movie .card-title", text: "Cine"
    get browse_path(tipo: "music", vista: "year")
    assert_response :success
    assert_select ".main-nav a[aria-current=page]", count: 1, text: "Música"
    assert_select ".media-album[href^='/albums/']", minimum: 1
  end

  test "legacy explorar redirects preserving encoded query and canonical filters resolve" do
    query = "tipo=movies&carpeta=Pel%C3%ADculas&orden=year&vista=all"
    get "/explorar?#{query}"
    assert_redirected_to "/inicio?#{query}"
    follow_redirect!
    assert_response :success
    assert_select "select#browse-sort option[selected][value=year]"
    assert_select ".media-movie .card-title", text: "Cine"
    get "/explorar"
    assert_redirected_to "/inicio"
    get browse_path(tipo: "series", carpeta: "nonexistent")
    assert_response :not_found
    get browse_path(tipo: "movies", q: "Cine")
    assert_redirected_to catalog_search_path(tipo: "movies", q: "Cine")
  end
end
