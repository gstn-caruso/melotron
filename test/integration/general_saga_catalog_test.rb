require "test_helper"
require "tmpdir"

class GeneralSagaCatalogTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @previous_socket = ENV["MELOTRON_SAGA_CODEX_SOCKET"]
    @root = Dir.mktmpdir("general-sagas")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = ""
    @source = MediaSource.new
    ["Películas/Dispersa A (1999).mp4", "Películas/Dispersa B (2005).mp4",
      "Series/Nova/S01E01.mp4", "Documental/Material adicional.mp4", "Música/Álbum/01 Tema.wav"].each { |path| file(path) }
    13.times { |i| file(format("Películas/Suelta %02d (1999).mp4", i+1)) }
    LibraryScan.new.call
    @one = item("Películas/Dispersa A (1999).mp4")
    @two = item("Películas/Dispersa B (2005).mp4")
    @series = MediaCollection.in_source(@source).find_by!(relative_path: "Series/Nova")
    @episode = item("Series/Nova/S01E01.mp4")
    @extra = item("Documental/Material adicional.mp4")
    @one.update!(file_modified_at: 1.hour.from_now, genres: ["Drama", "Action"], nfo_metadata: { "countries" => ["Argentina"] })
    @two.update!(genres: ["Comedy"], nfo_metadata: { "countries" => ["Chile"] })
    @episode.update!(year: 2011, genres: ["Drama"], nfo_metadata: { "countries" => ["Uruguay"] })
    @series.update!(year: 2011, nfo_metadata: { "countries" => ["Uruguay"] })
    @saga = CatalogSaga.create!(source_key: @source.key, title: "Saga Nova", root_path: "Sagas/Nova")
    [[@one, "movie"], [@two, "movie"], [@series, "series"], [@episode, "episode"], [@extra, "extra"]].each do |entry, role|
      @saga.members.create!(role: role, evidence: "manual", decision: "included",
        media_item: (entry if entry.is_a?(MediaItem)), media_collection: (entry if entry.is_a?(MediaCollection)))
    end
    @profile = Profile.create!(name: "Lector")
    @profile.media_activities.create!(media_item: @one, position: 30, duration: 100, played_at: Time.current)
    post sign_in_path, params: { profile_id: @profile.id }
    clear_enqueued_jobs
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = @previous_socket
    FileUtils.rm_rf(@root)
  end

  test "Inicio keeps one supplementary saga and independent members in ordinary shelves" do
    FileUtils.rm_rf(@root)
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
      get catalog_home_path
      assert_response :success
      assert_select "a.media-card[href^=?]", "#{catalog_saga_path(@saga)}?", count: 1
      assert_select "[aria-labelledby='continue-title'] a[href=?]", media_item_path(@one), count: 1
      assert_select ".home-catalog a[href=?]", media_item_path(@one), count: 0 # The pinned Argentine film stays in Seguir viendo.
      assert_select ".home-catalog a[href=?]", media_item_path(@two), minimum: 1
      assert_select ".home-catalog a[href=?]", media_collection_path(@series), minimum: 1
      assert_select "[aria-labelledby='category-1990-title'] .media-card", count: 12
      assert_select "a#category-1990-all"
      get catalog_home_path(categoria: "argentine_cinema")
      assert_response :success
      assert_select "a.media-card[href=?]", media_item_path(@one), count: 1
      get catalog_home_path(categoria: "1990")
      assert_response :success
      assert_select "a.media-card[href^=?]", "#{catalog_saga_path(@saga)}?", count: 0
      assert_select ".media-grid a.media-card", count: 14
      assert_select "a.media-card[href=?]", media_item_path(@one), count: 1
      get catalog_home_path(categoria: "series")
      assert_response :success
      assert_select "a.media-card[href^=?]", "#{catalog_saga_path(@saga)}?", count: 0
      assert_select "a.media-card[href=?]", media_collection_path(@series), count: 1
      get catalog_home_path(categoria: HomeCatalog::ALL_KEY)
      assert_response :success
      assert_select "a.media-card[href^=?]", "#{catalog_saga_path(@saga)}?", count: 0
      assert_select "a.media-card[href=?]", media_item_path(@episode), count: 1
      assert_select "a.media-card[href=?]", media_item_path(@extra), count: 1
    end
  end

  test "Movies, Series and Documental display independently classified works, not saga placeholders" do
    get browse_path(tipo: "movies", carpeta: "Películas", categoria: "Drama", anio: "1999")
    assert_response :success
    assert_select "a.media-card[href^=?]", "#{catalog_saga_path(@saga)}?", count: 0
    assert_select "a.media-card[href=?]", media_item_path(@one), count: 1
    assert_select "a.media-card[href=?]", media_collection_path(@series), count: 0
    get browse_path(tipo: "movies", carpeta: "Películas", categoria: "Drama", anio: "2005")
    assert_response :success
    assert_select "a.media-card[href=?]", media_item_path(@one), count: 0
    assert_select "a.media-card[href=?]", media_item_path(@two), count: 0
    get browse_path(tipo: "series", carpeta: "Series", categoria: "Drama", anio: "2011", pais: "Uruguay")
    assert_response :success
    assert_select "a.media-card[href^=?]", "#{catalog_saga_path(@saga)}?", count: 0
    assert_select "a.media-card[href=?]", media_collection_path(@series), count: 1
    get browse_path(carpeta: "Documental")
    assert_response :success
    assert_select "a.media-card[href^=?]", "#{catalog_saga_path(@saga)}?", count: 0
    assert_select "a.media-card[href=?]", media_item_path(@extra), count: 1
  end

  test "excluded or unavailable members and other origins are not suppressed or used for matches; search stays individual" do
    @saga.members.find_by!(media_item: @one).update!(decision: "excluded")
    @two.update!(available: false)
    foreign = CatalogSaga.create!(source_key: "foreign", root_path: "Sagas/Foreign", title: "Foreign")
    get browse_path(tipo: "movies", carpeta: "Películas", vista: "all")
    assert_response :success
    assert_select "a.media-card[href=?]", media_item_path(@one), count: 1
    assert_select "a.media-card[href^=?]", "#{catalog_saga_path(@saga)}?", count: 0
    assert_select "a.media-card[href^=?]", "#{catalog_saga_path(foreign)}?", count: 0
    get catalog_search_path(q: "Dispersa")
    assert_response :success
    assert_select "a.media-card[href=?]", media_item_path(@one), count: 1
    assert_select "a.media-card[href^=?]", "#{catalog_saga_path(@saga)}?", count: 0
    get browse_path(tipo: "music", carpeta: "Música")
    assert_response :success
    assert_select ".saga-grid", count: 0
  end

  private

  def file(path)
    f = Pathname(@root).join(path)
    f.dirname.mkpath
    f.write("synthetic")
  end

  def item(path)
    MediaItem.in_source(@source).find_by!(relative_path: path)
  end
end
