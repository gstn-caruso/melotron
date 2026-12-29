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
    @static = MediaCollection.in_source(@source).find_by!(relative_path: "Anime/Static")
    @genesis = CatalogSaga.in_source_key(@source.key).find_by!(root_path: "Anime/Películas/Genesis")
    @standalone = MediaCollection.in_source(@source).find_by!(relative_path: "Anime/Standalone")
    @independent = MediaItem.in_source(@source).find_by!(relative_path: "Anime/Películas/Independent.mp4")
    @movie = @orbit.members.find_by!(role: "movie").entry
    @episode = @orbit.members.find_by!(role: "episode").entry
    @static_episode = @static.available_items.find_by!(season: 1, episode: 1)
    @movie.update!(year: 2000, nfo_metadata: { "countries" => ["Chile"] })
    @episode.update!(year: 2004, nfo_metadata: { "countries" => ["Argentina"] })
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

  test "anime shows each persisted saga once and keeps ungrouped works in the ordinary catalog" do
    FileUtils.rm_rf(@root)
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
      get browse_path(carpeta: "Anime")
      assert_response :success
      [@orbit, @genesis].each do |saga|
        assert_select "a.media-card[href^=?]", "#{catalog_saga_path(saga)}?", count: 1
        saga.visible_members.each do |member|
          path = member.entry.is_a?(MediaCollection) ? media_collection_path(member.entry) : media_item_path(member.entry)
          assert_select "a.media-card[href=?]", path, count: 0
        end
      end
      assert_select "a.media-card[href=?]", media_collection_path(@standalone), count: 1
      assert_select "a.media-card[href=?]", media_collection_path(@static), count: 1
      assert_select "a.media-card[href=?]", media_item_path(@independent), count: 1
      assert_select ".saga-grid img", count: 0
      get catalog_saga_path(@orbit)
      assert_response :success
      assert_select "a.saga-series-link"
      assert_select "a.media-card[href^=?]", "#{media_item_path(@movie)}?", count: 1
    end
  end

  test "facets match a single real member including grouped episodes, not different members or excluded works" do
    get browse_path(carpeta: "Anime", anio: "2004", pais: "Argentina")
    assert_response :success
    assert_select "a.media-card[href^=?]", "#{catalog_saga_path(@orbit)}?", count: 1
    assert_select "a.media-card[href=?]", media_item_path(@independent), count: 1
    assert_select "a.media-card[href=?]", media_collection_path(@static), count: 0
    assert_select "#browse-anio option[selected][value='2004']"
    get browse_path(carpeta: "Anime", anio: "2004", pais: "Chile")
    assert_response :success
    assert_select "a.media-card[href^=?]", "#{catalog_saga_path(@orbit)}?", count: 0
    @orbit.members.find_by!(media_item: @movie).update!(decision: "excluded")
    get browse_path(carpeta: "Anime", anio: "2000", pais: "Chile")
    assert_response :success
    assert_select "a.media-card[href^=?]", "#{catalog_saga_path(@orbit)}?", count: 0
    assert_select "a.media-card[href=?]", media_item_path(@movie), count: 1
  end

  test "IMDb ordering uses member ratings without presenting a fictional saga rating" do
    [[@episode, 9.5], [@static_episode, 7.0], [@movie, 8.0]].each_with_index do |(entry, rating), index|
      entry.create_imdb_title_match!(imdb_id: "tt#{3000001 + index}", media_identity: entry.imdb_match_identity, rating: rating)
    end
    get browse_path(carpeta: "Anime", orden: "imdb", vista: "all")
    assert_response :success
    assert_equal [catalog_saga_path(@orbit), catalog_saga_path(@genesis)], css_select(".saga-grid a.media-card").map { |card| URI.parse(card["href"]).path }
    assert_select ".saga-grid .card-score", count: 0
    assert_select "[data-remote-focus='true']", count: 1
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
        get browse_path(carpeta: "Anime", vista: "all")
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

  test "year order uses matching members and unavailable or foreign sagas never appear" do
    @genesis.members.each { |member| member.entry.update!(available: false) }
    foreign=CatalogSaga.create!(source_key:"foreign",root_path:"Anime/Foreign",title:"Foreign")
    get browse_path(carpeta: "Anime", orden: "year", vista: "all")
    assert_response :success
    assert_equal [catalog_saga_path(@orbit)], css_select(".saga-grid a.media-card").map { |card| URI.parse(card["href"]).path }
    assert_select "a[href^=?]", "#{catalog_saga_path(foreign)}?", count: 0
    assert_select "a[href^=?]", "#{catalog_saga_path(@genesis)}?", count: 0
    get browse_path(tipo: "movies", carpeta: "Películas")
    assert_response :success
    assert_select ".saga-grid", count: 0
  end
end
