require "test_helper"
require "tmpdir"

class AnimeSagaCatalogTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @old_bridge = ENV["MELOTRON_SAGA_CODEX_SOCKET"]
    @root = Dir.mktmpdir("anime-sagas")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = ""
    %w[
      Anime/Orbit/Temporada_1/S01E01.mp4
      Anime/Orbit/Películas/Film.mp4
      Anime/Orbit/OAD/Special.mp4
      Anime/Static/Temporada_1/S01E01.mp4
      Anime/Static/Extras/Opening.mp4
      Anime/Películas/Genesis/First.mp4
      Anime/Películas/Genesis/Second.mp4
      Anime/Standalone/S01E01.mp4
      Anime/Películas/Independent.mp4
      Películas/Other.mp4
    ].each do |path|
      file = Pathname(@root).join(path.tr("_", " "))
      file.dirname.mkpath
      file.write("synthetic")
    end
    File.write(File.join(@root, "Anime/Películas/Genesis/First.nfo"), "<movie><title>Genesis I</title></movie>")
    File.write(File.join(@root, "Anime/Películas/Genesis/Second.nfo"), "<movie><title>Genesis II</title></movie>")
    LibraryScan.new.call
    @source = MediaSource.new
    @orbit = CatalogSaga.in_source_key(@source.key).find_by!(root_path: "Anime/Orbit")
    @orbit_series = @orbit.members.find_by!(role: "series").entry
    @static = MediaCollection.in_source(@source).find_by!(relative_path: "Anime/Static")
    @genesis = CatalogSaga.in_source_key(@source.key).find_by!(root_path: "Anime/Películas/Genesis")
    @standalone = MediaCollection.in_source(@source).find_by!(relative_path: "Anime/Standalone")
    @independent = MediaItem.in_source(@source).find_by!(relative_path: "Anime/Películas/Independent.mp4")
    @movie = @orbit.members.find_by!(role: "movie").entry
    @episode = @orbit.members.find_by!(role: "episode").entry
    @static_episode = @static.available_items.find_by!(season: 1, episode: 1)
    @movie.update!(year: 2000, nfo_metadata: { "countries" => ["Chile"] })
    @episode.update!(year: 2004, nfo_metadata: { "countries" => ["Argentina"] })
    @orbit_series.update!(year: 2004, nfo_metadata: { "countries" => ["Argentina"] })
    @static.update!(year: 2010, nfo_metadata: { "countries" => ["Chile"] })
    @static_episode.update!(year: 2010, nfo_metadata: { "countries" => ["Chile"] })
    @independent.update!(year: 2004, nfo_metadata: { "countries" => ["Argentina"] })
    @profile = Profile.create!(name: "Anime")
    post sign_in_path, params: { profile_id: @profile.id }
    clear_enqueued_jobs
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = @old_bridge
    FileUtils.rm_rf(@root)
  end

  test "Anime is a filter within independent Series and Movies, with sagas supplementary in Home" do
    FileUtils.rm_rf(@root)
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
      get browse_path(carpeta: "Anime")
      assert_redirected_to browse_path(tipo: "series", categoria: "Anime")
      follow_redirect!
      assert_response :success
      assert_select ".main-nav a", text: "Anime", count: 0
      assert_select ".main-nav [aria-current]", text: "Series"
      assert_select "#browse-genre option[selected][value='Anime']"
      [@orbit_series, @standalone, @static].each do |series|
        assert_select "a.media-card[href=?]", media_collection_path(series), count: 1
      end
      assert_select ".saga-grid", count: 0
      get browse_path(tipo: "movies", carpeta: "Películas", categoria: "Anime")
      assert_response :success
      assert_select ".main-nav [aria-current]", text: "Películas"
      [@movie, @independent, *@genesis.visible_members.map(&:entry)].each do |film|
        assert_select "a.media-card[href=?]", media_item_path(film), count: 1
      end
      other = MediaItem.in_source(@source).find_by!(title: "Other")
      assert_select "a.media-card[href=?]", media_item_path(other), count: 0
      get browse_path(tipo: "movies", carpeta: "Películas", vista: "all")
      assert_select "a.media-card[href=?]", media_item_path(other), count: 1
      assert_select "a.media-card[href=?]", media_item_path(@movie), count: 1
      get catalog_home_path
      [@orbit, @genesis].each do |saga|
        assert_select "a.media-card[href^=?]", "#{catalog_saga_path(saga)}?", count: 1
      end
      get catalog_home_path(categoria: HomeCatalog::ALL_KEY)
      assert_select "a.media-card[href=?]", media_collection_path(@orbit_series), count: 1
      assert_select "a.media-card[href=?]", media_item_path(@movie), count: 1
      get catalog_search_path(q: @movie.display_title)
      assert_select "a.media-card[href=?]", media_item_path(@movie), count: 1
      get catalog_saga_path(@orbit, return_url: browse_path(tipo: "movies", carpeta: "Películas"))
      assert_select ".main-nav [aria-current]", text: "Películas"
    end
  end

  test "advanced filters and saga exclusion do not alter independent title access" do
    get browse_path(tipo: "series", categoria: "Anime", anio: "2004", pais: "Argentina")
    assert_response :success
    assert_select "a.media-card[href=?]", media_collection_path(@orbit_series), count: 1
    assert_select "a.media-card[href=?]", media_collection_path(@static), count: 0
    assert_select "#browse-anio option[selected][value='2004']"
    get browse_path(tipo: "series", categoria: "Anime", anio: "2004", pais: "Chile")
    assert_response :success
    assert_select "a.media-card[href=?]", media_collection_path(@orbit_series), count: 0
    @orbit.members.find_by!(media_item: @movie).update!(decision: "excluded")
    get browse_path(tipo: "movies", carpeta: "Películas", categoria: "Anime", anio: "2000", pais: "Chile")
    assert_response :success
    assert_select "a.media-card[href=?]", media_item_path(@movie), count: 1
  end

  test "IMDb ordering uses real independent title scores rather than saga scores" do
    [[@orbit_series, 9.5], [@static, 7.0], [@movie, 8.0]].each_with_index do |(entry, rating), index|
      entry.create_imdb_title_match!(imdb_id: "tt#{3000001 + index}", media_identity: entry.imdb_match_identity, rating: rating)
    end
    get browse_path(tipo: "series", categoria: "Anime", orden: "imdb", vista: "all")
    assert_response :success
    assert_equal [media_collection_path(@orbit_series), media_collection_path(@static), media_collection_path(@standalone)],
      css_select(".media-grid a.media-card").map { |card| card["href"] }
    assert_select ".saga-grid", count: 0
  end

  test "member metadata and saga relationships are preloaded rather than queried per episode" do
    @episode.create_imdb_title_match!(imdb_id: "tt4000001", media_identity: @episode.imdb_match_identity, rating: 8)
    @episode.record_catalog_metadata("cinemeta", { "imdb_id" => "tt4000001", "countries" => ["Argentina"] })
    count_queries = lambda do
      count = 0
      observer = lambda do |*, payload|
        if !payload[:cached] && payload[:sql].match?(/\bFROM "(?:catalog_sagas|catalog_saga_members|imdb_title_matches|imdb_match_decisions)"/i)
          count += 1
        end
      end
      ActiveSupport::Notifications.subscribed(observer, "sql.active_record") do
        get browse_path(tipo: "series", categoria: "Anime", vista: "all")
        assert_response :success
      end
      count
    end
    before = count_queries.call
    (2..20).each do |n|
      entry = MediaItem.create!(source_key: @source.key, kind: "episode", category: "Anime",
        relative_path: "Anime/Orbit/Temporada 1/S01E#{n}.mp4", title: "Episode #{n}",
        media_collection: @episode.media_collection, search_text: "episode", season: 1, episode: n,
        byte_size: 1, file_modified_at: Time.current, scan_token: "test", available: true)
      entry.create_imdb_title_match!(imdb_id: "tt#{4000000 + n}", media_identity: entry.imdb_match_identity, rating: 8)
      entry.record_catalog_metadata("cinemeta", { "imdb_id" => "tt#{4000000 + n}", "countries" => ["Argentina"] })
      @orbit.members.create!(media_item: entry, role: "episode", evidence: "series_membership")
    end
    assert_operator count_queries.call, :<=, before + 1
  end

  test "anime film filter excludes unavailable works and western animation is not anime" do
    @genesis.members.each { |member| member.entry.update!(available: false) }
    western = MediaItem.in_source(@source).find_by!(title: "Other")
    western.update!(genres: ["Animation"])
    get browse_path(tipo: "movies", carpeta: "Películas", categoria: "Anime", orden: "year")
    assert_response :success
    assert_select "a.media-card[href=?]", media_item_path(@movie), count: 1
    assert_select "a.media-card[href=?]", media_item_path(western), count: 0
    @genesis.members.each { |member| assert_select "a.media-card[href=?]", media_item_path(member.entry), count: 0 }
    get browse_path(tipo: "movies", carpeta: "Películas", categoria: "Animación")
    assert_select "a.media-card[href=?]", media_item_path(western), count: 1
    western.update!(nfo_metadata: { "tags" => ["Anime"] })
    get browse_path(tipo: "movies", carpeta: "Películas", categoria: "Anime")
    assert_select "a.media-card[href=?]", media_item_path(western), count: 1
  end
end
