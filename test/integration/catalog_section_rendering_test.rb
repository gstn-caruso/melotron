require "test_helper"
require "tmpdir"

class CatalogSectionRenderingTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("section-composition")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @a = Profile.create!(name: "Perfil A")
    @b = Profile.create!(name: "Perfil B")
    @first = media("Primera película", "movie", "Películas", genres: ["Drama"], year: 1985)
    @second = media("Segunda película", "movie", "Películas", genres: ["Drama"], year: 1987)
    @saga_movie = media("Película de saga", "movie", "Anime", genres: ["Drama"], year: 1988)
    @series = collection("Serie de saga", "series", "Anime")
    @saga = CatalogSaga.create!(source_key: @source.key, title: "Saga original", root_path: "Anime/Saga")
    @saga.members.create!(media_collection: @series, role: "series", evidence: "manual")
    @saga.members.create!(media_item: @saga_movie, role: "movie", evidence: "manual")
    @album = collection("Álbum prueba", "album", "Música", artist: "Artista prueba", year: 1975)
    @track = media("Pista prueba", "track", "Música", media_collection: @album, artist: "Artista prueba")
    @playlist_a = @a.music_playlists.create!(source_key: @source.key, title: "Lista privada A")
    @playlist_b = @b.music_playlists.create!(source_key: @source.key, title: "Lista privada B")
    @a.media_activities.create!(media_item: @first, position: 20, duration: 100, played_at: Time.current)
    @b.media_activities.create!(media_item: @second, position: 30, duration: 100, played_at: Time.current)
    login(@a)
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
    FileUtils.rm_rf(@root)
  end

  test "a prior month plan orders public shelves but Continue Watching remains private and new entries stay accessible" do
    home = HomeCatalog.new(items: items, collections: collections, source_key: @source.key)
    shelves = CatalogSectionShelves.home(catalog: home).shelves
    drama = shelves.find { |shelf| shelf.entries.include?(@first) && shelf.entries.include?(@second) }
    plan = publish_plan("home", [
      block(drama.key, "featured_grid", [@second, @first]),
      block("sagas", "compact", [shelves.find { |shelf| shelf.key == "sagas" }.entries.first])
    ], period: Date.current.prev_month.beginning_of_month)
    newcomer = media("Película nueva", "movie", "Películas", genres: ["Drama"], year: 1986)
    assert_no_enqueued_jobs do
      get catalog_home_path
      assert_response :success
      assert_select ".home-screen > #continue-watching .media-card[href=?]", media_item_path(@first)
      assert_select ".catalog-grid--featured_grid > .media-card-shell:first-child .media-card[href=?]", media_item_path(@second)
      assert_select ".catalog-grid--compact .media-card[href^=?]", catalog_saga_path(@saga), count: 1
      assert_select ".media-card[href=?]", media_item_path(@first), count: 1
      assert_select ".media-card[href=?]", media_item_path(@saga_movie), count: 0
      assert_select ".media-card[href=?]", media_item_path(newcomer), count: 1
      assert_select "#planned-catalog-all[href=?]", catalog_home_path(categoria: HomeCatalog::ALL_KEY)
      assert_select "a[href=?]", catalog_home_path(categoria: drama.key.delete_prefix("home:"), desde_portada: 1)

      login(@b)
      get catalog_home_path
      assert_select "#continue-watching .media-card[href=?]", media_item_path(@second)
      assert_select ".catalog-grid--featured_grid > .media-card-shell:first-child .media-card[href=?]", media_item_path(@first)
      assert_select ".media-card[href=?]", media_item_path(@second), count: 1
      assert_select ".media-card[href=?]", media_item_path(newcomer), count: 1

      @first.update!(available: false)
      get catalog_home_path
      assert_select ".media-card[href=?]", media_item_path(@first), count: 0
      assert_select ".catalog-grid--featured_grid", count: 1
    end
    assert_equal plan.id, CatalogSectionPlan.find(plan.id).id
    get catalog_home_path(categoria: drama.key.delete_prefix("home:"), desde_portada: 1)
    assert_select ".home-category-screen a[href=?]", catalog_home_path(anchor: "category-#{drama.key.delete_prefix('home:')}-all")
  end

  test "a design from another source never applies and the deterministic fallback remains usable" do
    CatalogSectionPlan.create!(source_key: "other-source", surface: "home", locale: "es", period: Date.current.beginning_of_month,
      state: "completed", published_payload: { "sections" => [block("home:drama", "featured_grid", [@first])] },
      published_signature: "a" * 64, published_model: "gpt-6.3-astra", generated_at: Time.current)
    assert_no_enqueued_jobs do
      get catalog_home_path
      assert_response :success
      assert_select "[class*='catalog-grid--']", count: 0
      assert_select ".media-card[href=?]", media_item_path(@first)
    end
  end

  test "only unfiltered landing follows a published movie design; native filters and full catalogue stay unchanged" do
    shelves = browse_shelves("movies")
    genre = shelves.find { |shelf| shelf.key.start_with?("genre:") && shelf.entries.include?(@first) }
    publish_plan("movies", [block(genre.key, "featured_grid", [@second, @first])])
    assert_no_enqueued_jobs do
      get browse_path(tipo: "movies", carpeta: "Películas")
      assert_response :success
      assert_select ".catalog-grid--featured_grid > .media-card-shell:first-child .media-card[href=?]", media_item_path(@second)
      assert_select "select[name=orden]", count: 1
      assert_select "select[name=categoria]", count: 1
      assert_select "#planned-catalog-all[href=?]", browse_path(tipo: "movies", carpeta: "Películas", vista: "all")
      get browse_path(tipo: "movies", carpeta: "Películas", orden: "year")
      assert_response :success
      assert_select "[class*='catalog-grid--']", count: 0
      get browse_path(tipo: "movies", carpeta: "Películas", vista: "all")
      assert_response :success
      assert_select "[class*='catalog-grid--']", count: 0
      assert_select ".media-card[href=?]", media_item_path(@first)
      get catalog_search_path(q: @second.display_title, tipo: "movies")
      assert_response :success
      assert_select "[class*='catalog-grid--']", count: 0
      assert_select ".media-card[href=?]", media_item_path(@second)
    end
  end

  test "music design is public while playlist rows are private and explicit artist view bypasses it" do
    shelf = browse_shelves("music").find { |candidate| candidate.entries.include?(@album) }
    publish_plan("music", [block(shelf.key, "compact", [@album])])
    assert_no_enqueued_jobs do
      get browse_path(tipo: "music", carpeta: "Música")
      assert_response :success
      assert_select ".catalog-grid--compact .media-card[href=?]", media_collection_path(@album)
      assert_select ".media-playlist[href=?]", music_playlist_path(@playlist_a)
      assert_select ".media-playlist[href=?]", music_playlist_path(@playlist_b), count: 0
      assert_select "#planned-catalog-all[href=?]", browse_path(tipo: "music", carpeta: "Música", vista: "artist")
      login(@b)
      get browse_path(tipo: "music", carpeta: "Música")
      assert_select ".catalog-grid--compact .media-card[href=?]", media_collection_path(@album)
      assert_select ".media-playlist[href=?]", music_playlist_path(@playlist_a), count: 0
      assert_select ".media-playlist[href=?]", music_playlist_path(@playlist_b)
      get browse_path(tipo: "music", carpeta: "Música", vista: "artist")
      assert_select "[class*='catalog-grid--']", count: 0
    end
  end

  test "planned music and supplementary cards keep the same indexed audio formats as the complete artist view" do
    paths = ["Música/Artista/Disco mixto/01 Silencio.flac", "Música/Artista/Disco mixto/02 Copia.MP3"] +
      (1..13).map { |index| format("Música/Suelta%02d.mp3", index) }
    paths.each do |relative|
      file = Pathname(@root).join(relative)
      file.dirname.mkpath
      file.write("synthetic media")
    end
    LibraryScan.new(@source).call
    album = collections.find_by!(title: "Disco mixto")
    loose = items.find_by!(relative_path: "Música/Suelta01.mp3")
    shelves = browse_shelves("music")
    album_shelf = shelves.find { |shelf| shelf.entries.include?(album) }
    track_shelf = shelves.find { |shelf| shelf.entries.include?(loose) }
    publish_plan("music", [block(album_shelf.key, "featured_grid", [album]), block(track_shelf.key, "compact", [loose])])

    assert_no_enqueued_jobs do
      get browse_path(tipo: "music", carpeta: "Música")
      assert_response :success
      assert_select ".catalog-grid--featured_grid .media-album[href=?] .card-audio-meta", media_collection_path(album), text: "FLAC / MP3"
      assert_select ".catalog-grid--compact .media-track[href=?] .card-audio-meta", media_item_path(loose), text: "MP3"
      assert_select "section[aria-labelledby='planned-more-title'] .media-track .card-audio-meta", text: "MP3", count: 1
      assert_select ".card-audio-meta", count: 14

      get browse_path(tipo: "music", carpeta: "Música", vista: "artist")
      assert_response :success
      assert_select ".media-album[href=?] .card-audio-meta", media_collection_path(album), text: "FLAC / MP3"
      assert_select ".media-track .card-audio-meta", text: "MP3", count: 13
      assert_select ".card-audio-meta", count: 14
    end
  end

  private

  def items = MediaItem.in_source(@source)
  def collections = MediaCollection.in_source(@source)

  def media(title, kind, category, **attributes)
    MediaItem.create!(source_key: @source.key, title: title, kind: kind, category: category,
      relative_path: "#{category}/#{title}.mp4", search_text: MediaText.normalize(title), byte_size: 1,
      file_modified_at: Time.current, scan_token: "fixture", **attributes)
  end

  def collection(title, kind, category, **attributes)
    MediaCollection.create!(source_key: @source.key, title: title, kind: kind, category: category,
      relative_path: "#{category}/#{title}", search_text: MediaText.normalize(title), scan_token: "fixture", **attributes)
  end

  def login(profile)
    post sign_in_path, params: { profile_id: profile.id }
  end

  def browse_shelves(surface)
    folder = { "movies" => "Películas", "music" => "Música" }.fetch(surface)
    filter = CatalogBrowseFilter.new(tab: surface, query: nil, folder: folder, category: nil, order: nil,
      view: nil, folders: LibraryIndex.folders_for(@source), advanced: {})
    listing = CatalogBrowse.new(filter, items: items, collections: collections, activities: MediaActivity.none, source_key: @source.key).listing
    CatalogSectionShelves.browse(listing: listing, filter: filter).shelves
  end

  def block(key, variant, entries)
    { "key" => key, "variant" => variant, "entries" => entries.map { |entry| CatalogSectionShelves.reference(entry) } }
  end

  # Published plans are real database records; no provider invocation.
  def publish_plan(surface, sections, period: Date.current.beginning_of_month)
    CatalogSectionPlan.create!(source_key: @source.key, surface: surface, locale: "es", period: period, state: "completed",
      published_payload: { "sections" => sections }, published_signature: "a" * 64, published_model: "gpt-6.3-astra", generated_at: Time.current)
  end
end
