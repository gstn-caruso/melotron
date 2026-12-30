require "test_helper"
require "tmpdir"

class AlbumResourceTest < ActionDispatch::IntegrationTest
  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("album-resource")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    add_file("Música/Artista/Disco/01 - Tema.mp3")
    add_file("Series/Órbita/S01E01.mp4")
    LibraryScan.new(@source).call
    @album = MediaCollection.in_source(@source).find_by!(kind: "album")
    @track = @album.available_items.sole
    @series = MediaCollection.in_source(@source).find_by!(kind: "series")
    @profile = Profile.create!(name: "Album fixture")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    FileUtils.rm_rf(@root)
  end

  test "music catalog, search, artist and playback details link to the album resource" do
    canonical = "/albums/#{@album.id}"
    assert_equal canonical, media_collection_path(@album)
    assert_equal canonical, Rails.application.routes.url_helpers.media_collection_path(@album)
    assert_equal "#{canonical}#tracks", media_collection_path(@album, anchor: "tracks")
    assert_equal "https://example.test#{canonical}", Rails.application.routes.url_helpers.media_collection_url(@album, host: "example.test", protocol: "https")

    get browse_path(tipo: "music")
    assert_response :success
    assert_select ".media-album[href=?]", canonical, minimum: 1
    get catalog_search_path(q: "Disco", tipo: "music")
    assert_response :success
    assert_select ".media-album[href=?]", canonical, minimum: 1
    get music_artist_path(nombre: "Artista")
    assert_response :success
    assert_select ".media-album[href=?]", canonical, count: 1

    get canonical
    assert_response :success
    assert_select ".album-view h1", text: "Disco"
    assert_select ".main-nav a[aria-current=page]", text: "Música"
    assert_select "a[data-album-fallback][href=?]", media_item_path(@track, reproducir: 1)
    assert_select "a[data-audio-track][href=?]", media_item_path(@track, reproducir: 1)
    assert_select ".album-view a[data-remote-back-fallback][href=?]", browse_path(tipo: "music")
    assert_select ".album-view header img[src=?]", collection_art_path(@album)

    get media_item_path(@track)
    assert_response :success
    assert_select ".detail-overview a[data-remote-return][href=?]", canonical
    post favorite_collection_path(@album), params: { favorite: true }
    assert_redirected_to canonical
    assert @profile.collection_favorites.exists?(media_collection: @album)
    get favorites_path
    assert_select ".media-album[href=?]", canonical, minimum: 1
  end

  test "legacy album detail redirects without losing the query or Turbo navigation" do
    query = "reproducir=1&lista=music&return_url=%2Finicio&x=uno&x=dos"
    get "#{legacy_media_collection_path(@album)}?#{query}", headers: { "Accept" => "text/html, application/xhtml+xml" }
    assert_redirected_to "/albums/#{@album.id}?#{query}"
    follow_redirect!
    assert_response :success
    assert_select ".album-view h1", text: "Disco"
    assert_select "a[data-audio-track][href=?]", media_item_path(@track, reproducir: 1)
    # Existing operation URL remains available and identity does not change.
    assert_equal "/coleccion/#{@album.id}/portada", collection_art_path(@album)
    assert_equal "/coleccion/#{@album.id}/favorito", favorite_collection_path(@album)

    get legacy_media_collection_path(@series, temporada: "1")
    assert_redirected_to series_path(@series.series_slug, temporada: "1")
  end

  test "album route is source and type scoped and does not let the query replace the id" do
    get "/albums/#{@series.id}"
    assert_response :not_found
    get "/albums/#{@album.id}?id=#{@series.id}"
    assert_response :success
    assert_select ".album-view h1", text: "Disco"
    foreign = @album.dup
    foreign.update!(source_key: "foreign")
    get "/albums/#{foreign.id}"
    assert_response :not_found
    @album.update!(available: false)
    get "/albums/#{@album.id}"
    assert_response :not_found
    get legacy_media_collection_path(@album)
    assert_response :not_found
  end

  private

  def add_file(relative)
    path = Pathname(@root).join(relative)
    path.dirname.mkpath
    path.write("synthetic")
  end
end
