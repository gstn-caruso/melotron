require "test_helper"
require "tmpdir"

class CatalogSagasTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @old_model = ENV["MELOTRON_SAGA_CODEX_SOCKET"]
    @old_admins = ENV["MELOTRON_ADMIN_PROFILE_IDS"]
    @root = Dir.mktmpdir("saga-page")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = ""
    @source = MediaSource.new
    %w[
      Anime/Orbit/Temporada_1/S01E01.mp4
      Anime/Orbit/Temporada_2/S02E01.mp4
      Anime/Orbit/Películas/Film.mp4
      Anime/Orbit/OAD/Special.mp4
      Anime/Orbit/Extra/Opening.mp4
      Películas/Otra.mp4
    ].each do |relative|
      file = Pathname(@root).join(relative.tr("_", " "))
      file.dirname.mkpath
      file.write("synthetic")
    end
    LibraryScan.new(@source).call
    @saga = CatalogSaga.in_source_key(@source.key).sole
    @admin = Profile.create!(name: "Admin", password: "synthetic-password")
    @reader = Profile.create!(name: "Reader")
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @admin.id.to_s
    post sign_in_path, params: { profile_id: @reader.id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = @old_model
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @old_admins
    FileUtils.rm_rf(@root)
  end

  test "supplementary saga has safe origin navigation and independent member detail marks its category" do
    series_file = Pathname(@root).join("Series/Segunda/S01E01.mp4")
    series_file.dirname.mkpath
    series_file.write("synthetic")
    LibraryScan.new(@source).call
    @saga.reload
    movie = MediaItem.in_source(@source).find_by!(title: "Otra")
    movie.update!(year: 2020)
    other_series = MediaCollection.in_source(@source).find_by!(category: "Series")
    @saga.members.create!(media_collection: other_series, role: "series", evidence: "manual", decision: "included")
    @saga.members.create!(media_item: movie, role: "movie", evidence: "manual", decision: "included")
    series = @saga.members.where(role: "series").map(&:entry).find { |entry| entry.category == "Anime" }
    get catalog_home_path
    card = css_select("a#catalog_saga_#{@saga.id}").first
    assert card
    assert_select "a#catalog_saga_#{@saga.id}.media-poster .card-heading .card-title", text: @saga.display_title
    assert_select "a#catalog_saga_#{@saga.id} > .card-meta", count: 1
    get card["href"]
    assert_response :success
    assert_select '.topbar .cinema-brand[aria-current="location"]', text: "Melotron", count: 1
    assert_select ".saga-overview .back-link[href=?]", "#{catalog_home_path}#catalog_saga_#{@saga.id}"
    get media_collection_path(series)
    assert_response :success
    assert_select ".main-nav [aria-current]", text: "Series", count: 1
    get media_item_path(movie)
    assert_response :success
    assert_select ".main-nav [aria-current]", text: "Películas", count: 1
    get catalog_saga_path(@saga)
    assert_select ".main-nav [aria-current]", text: "Series", count: 1
    get catalog_saga_path(@saga, return_url: media_collection_path(series))
    assert_select ".main-nav [aria-current]", text: "Series", count: 1
    get catalog_saga_path(@saga, return_url: media_item_path(movie))
    assert_select ".main-nav [aria-current]", text: "Películas", count: 1
    get catalog_saga_path(@saga, return_url: "//example.invalid")
    assert_select ".main-nav [aria-current]", text: "Series", count: 1
    get catalog_saga_path(@saga, return_url: "/explorar?carpeta=Inventada")
    assert_select ".main-nav [aria-current]", text: "Series", count: 1
    get catalog_saga_path(@saga, return_url: "/inicio?categoria=2020", nav_section: HomeCatalog.folder_key("Inventada"))
    assert_select ".topbar .cinema-brand[aria-current]", text: "Melotron", count: 1
  end

  test "the saga route is local, available, grouped by recorded roles and contains no duplicate works or new inference" do
    FileUtils.rm_rf(@root)
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
      get catalog_sagas_path
      assert_response :success
      assert_select "a[href=?]", catalog_saga_path(@saga), count: 1
      get catalog_saga_path(@saga)
      assert_response :success
      assert_select "h1", text: "Orbit"
      series = @saga.members.find_by!(role: "series").entry
      assert_select ".saga-overview .detail-cover img", count: 0
      first = @saga.members.find_by!(role: "episode", media_item: series.available_items.find_by!(season: 1)).entry
      second = @saga.members.find_by!(role: "episode", media_item: series.available_items.find_by!(season: 2)).entry
      ova = @saga.members.find_by!(role: "ova").entry
      extra = @saga.members.find_by!(role: "extra").entry
      film = @saga.members.find_by!(role: "movie").entry
      assert_select ".saga-intro .detail-meta", text: "2 obras disponibles"
      assert_select "select[name=seccion], .episode-list, #saga-primary-play, [data-card-play], .media-card .card-action, .media-card progress, .media-card .card-favorite-indicator", count: 0
      assert_select "a.media-card[href^=?]", "#{media_collection_path(series)}?", count: 1
      assert_select "a.media-card[href^=?]", "#{media_item_path(first)}?", count: 0
      assert_select "a.media-card[href^=?]", "#{media_item_path(second)}?", count: 0
      assert_select "section[aria-labelledby=saga-ova-title] .media-card[href^=?]", "#{media_item_path(ova)}?", count: 1
      assert_select "section[aria-labelledby=saga-extra-title] .media-card[href^=?]", "#{media_item_path(extra)}?", count: 1
      assert_select "section[aria-labelledby=saga-extra-title] .card-meta", text: series.display_title
      assert_select "section[aria-labelledby=saga-movie-title] .card-meta", count: 0
      assert_select "section[aria-labelledby=saga-movie-title] .media-card[href^=?]", "#{media_item_path(film)}?", count: 1
      assert_select ".media-grid .media-card img", count: 0
      assert_select "section[aria-labelledby=saga-extra-title] .media-card img", count: 0
      assert_select "a[href=?]", edit_catalog_saga_path(@saga), count: 0
    end
  end

  test "a declared OAD release appears as one independent work with its own ficha, retaining extras" do
    path = Pathname(@root).join("Anime/Orbit/OAD/Second.mp4")
    path.write("synthetic")
    LibraryScan.new(@source).call
    series = @saga.members.find_by!(role: "series").entry
    chapters = @saga.members.where(role: "ova").map(&:entry)
    release = SeriesReleaseDeclaration.new(parent: series, saga: @saga, root_path: "Anime/Orbit/OAD",
      item_ids: chapters.map(&:id), distribution: "oad", title: "Orbit Archive",
      source_url: "https://example.invalid/archive", year: 2013, synopsis: "Verified synthetic edition.").call

    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
      get catalog_saga_path(@saga)
      assert_response :success
      assert_select ".saga-intro .detail-meta", text: "3 obras disponibles"
      assert_select "section[aria-labelledby=saga-series-title] .media-card", count: 1
      assert_select "section[aria-labelledby=saga-ova-title] .media-card[href=?]", media_collection_path(release, saga: @saga.id), count: 1
      assert_select "section[aria-labelledby=saga-extra-title] .media-card", count: 1
      chapters.each { |item| assert_select ".media-card[href^=?]", "#{media_item_path(item)}?", count: 0 }
      get media_collection_path(release, saga: @saga.id)
      assert_response :success
      assert_select ".series-overview h1", text: "Orbit Archive"
      assert_select ".episode-row", count: 2
      assert_select ".back-link[href=?]", catalog_saga_path(@saga, anchor: ActionView::RecordIdentifier.dom_id(release, "saga-series"))
      # The raw saga role remains OVA, but the release has its own seasons.
      chapter = chapters.last
      chapter.update!(season: 2, episode: 1)
      actual_section = "series-#{release.id}-season-2"
      get media_item_path(chapter, saga: @saga.id, seccion: "ova")
      assert_response :success
      assert_select ".detail-overview .back-link[href=?]", media_collection_path(release, saga: @saga.id, temporada: "2", anchor: "episode-#{chapter.id}")
      get media_collection_path(release, saga: @saga.id, temporada: "2")
      assert_select "select[name=temporada] option[selected][value='2']"
      assert_select ".episode-card[href=?]", media_item_path(chapter, saga: @saga.id, seccion: actual_section)
    end
  end

  test "an independent movie reuses its cached own artwork if a poster and backdrop are absent" do
    film = @saga.members.find_by!(role: "movie").entry
    file = MediaFiles.new(film).send(:artifact_path, "art.webp")
    FileUtils.mkdir_p(file.dirname)
    File.binwrite(file, "RIFF\x00\x00\x00\x00WEBP".b)
    FileUtils.rm_rf(@root)
    get catalog_saga_path(@saga)
    assert_response :success
    assert_select "section[aria-labelledby=saga-movie-title] .media-card img[src=?]", media_art_path(film, cache: 1), count: 1
    get media_art_path(film, cache: 1)
    assert_response :success
  ensure
    FileUtils.rm_f(file) if file
  end

  test "saga extra and its own ficha use only the exact first-frame cache" do
    extra = @saga.members.find_by!(role: "extra").entry
    ova = @saga.members.find_by!(role: "ova").entry
    files = MediaFiles.new(extra)
    old = files.send(:artifact_path, "art.webp")
    file = files.send(:artifact_path, MediaFiles::EXTRA_FRAME_CACHE)
    FileUtils.mkdir_p(file.dirname)
    File.binwrite(old, "RIFF\x00\x00\x00\x00WEBP".b)
    FileUtils.rm_rf(@root)
    get catalog_saga_path(@saga)
    assert_response :success
    assert_select "section[aria-labelledby=saga-extra-title] .media-card img", count: 0
    get media_art_path(extra, extra_thumbnail: 1)
    assert_response :not_found
    File.binwrite(file, "RIFF\x00\x00\x00\x00WEBP".b)
    get catalog_saga_path(@saga)
    assert_select "section[aria-labelledby=saga-extra-title] .media-card img[src=?]", media_art_path(extra, extra_thumbnail: 1), count: 1
    get media_item_path(extra, saga: @saga.id, seccion: "extra")
    assert_response :success
    assert_select "header .detail-cover img[src=?]", media_art_path(extra, extra_thumbnail: 1), count: 1
    get media_art_path(extra, extra_thumbnail: 1)
    assert_response :success
    get media_art_path(ova, extra_thumbnail: 1)
    assert_response :not_found
  ensure
    FileUtils.rm_f([file, old].compact)

  end

  test "saga opens independent work directly and preserves a safe context through details and return" do
    series = @saga.members.find_by!(role: "series").entry
    first = series.available_items.find_by!(season: 1)
    second = series.available_items.find_by!(season: 2)
    origin = browse_path(carpeta: "Anime", orden: "year", anchor: "catalog_saga_#{@saga.id}")
    section = "series-#{series.id}-season-2"
    context = { saga: @saga.id, seccion: section, return_url: origin }
    @reader.media_activities.create!(media_item: second, position: 25, duration: 100, played_at: Time.current)
    get catalog_saga_path(@saga, seccion: section, return_url: origin)
    assert_response :success
    assert_select ".saga-overview .back-link[data-remote-return-exact][href=?]", origin
    assert_select "#saga-primary-play, .saga-play", count: 0
    assert_select ".saga-intro .saga-information .saga-counts", count: 1
    assert_select ".episode-list, select[name=seccion]", count: 0
    assert_select "section[aria-labelledby=saga-series-title] .media-card[href=?]", media_collection_path(series, **context), count: 1
    assert_select ".saga-overview .back-link[hidden][data-remote-back-fallback]", count: 1

    get media_item_path(second, **context)
    assert_response :success
    assert_select ".detail-overview .back-link[data-remote-return-exact][href=?]", media_collection_path(series, saga: @saga.id, return_url: origin, temporada: "2", anchor: "episode-#{second.id}")
    assert_select ".detail-actions a[href=?]", media_item_path(second, reproducir: 1, **context)
    assert_select ".detail-actions a[href=?]", catalog_saga_path(@saga), count: 0
    patch media_watch_activity_path(second, **context), params: { operation: "watched" }
    assert_redirected_to media_item_path(second, **context, anchor: "watch-status")
    assert @reader.media_activities.find_by!(media_item: second).watched?
    post media_discussion_comments_path(tipo: "titulo", id: second.id, **context), params: { feedback: { rating: "4" } }
    assert_redirected_to media_item_path(second, **context, anchor: "comunidad")
    get media_collection_path(series, **context)
    assert_response :success
    assert_select ".detail-overview .back-link[href=?]", catalog_saga_path(@saga, return_url: origin, anchor: ActionView::RecordIdentifier.dom_id(series, "saga-series"))
    assert_select ".detail-actions a[href^=?]", "#{catalog_saga_path(@saga)}?", count: 0

    get media_item_path(first, saga: 99999, return_url: "https://example.invalid")
    assert_response :success
    assert_select ".detail-overview .back-link[href=?]", media_collection_path(series, temporada: "1", anchor: "series-episodes")
    # Existing but excluded memberships must not become navigation shortcuts.
    hidden = CatalogSaga.create!(source_key: @source.key, root_path: "Anime/Hidden", title: "Oculta")
    hidden.members.create!(media_item: first, role: "episode", evidence: "manual", decision: "excluded")
    get media_item_path(first, saga: hidden.id)
    assert_select ".detail-overview .back-link[href=?]", media_collection_path(series, temporada: "1", anchor: "series-episodes")
    get catalog_saga_path(@saga, return_url: "//example.invalid/")
    assert_select ".saga-overview .back-link[href=?]", catalog_sagas_path
    get catalog_saga_path(@saga, return_url: "/titulo/#{first.id}?reproducir=1")
    assert_select ".saga-overview .back-link[href=?]", catalog_sagas_path
  end

  test "series details retain saga origin through season selection and actual member playback" do
    series = @saga.members.find_by!(role: "series").entry
    first = series.available_items.find_by!(season: 1)
    second = series.available_items.find_by!(season: 2)
    origin = browse_path(carpeta: "Anime", orden: "year", anchor: "catalog_saga_#{@saga.id}")
    context = { saga: @saga.id, seccion: "series-#{series.id}-season-2", return_url: origin }
    first_context = context.merge(seccion: "series-#{series.id}-season-1")
    movie = @saga.members.find_by!(role: "movie").entry
    get media_collection_path(series, **context)
    assert_response :success
    assert_select "select[name=temporada] option[selected][value='2']"
    assert_select "input[name=saga][value=?]", @saga.id.to_s
    assert_select "input[name=return_url][value=?]", origin
    assert_select ".episode-card[href=?]", media_item_path(second, **context)

    get media_collection_path(series, temporada: "1", **context)
    assert_response :success
    assert_select ".episode-card[href=?]", media_item_path(first, **first_context)
    assert_select ".detail-actions a[href=?]", media_item_path(first, reproducir: 1, **first_context)
    assert_select ".media-card[href=?]", media_item_path(movie, **first_context)
    assert_select ".imdb-episode-cell", count: 0
    assert_select ".detail-overview .back-link[href=?]", catalog_saga_path(@saga, return_url: origin, anchor: ActionView::RecordIdentifier.dom_id(series, "saga-series"))
    get media_item_path(first, **context)
    assert_select ".detail-overview .back-link[href=?]", media_collection_path(series, saga: @saga.id, return_url: origin, temporada: "1", anchor: "episode-#{first.id}")
    get media_item_path(first, reproducir: 1, **context)
    assert_select ".video-back[data-remote-return-exact][href=?]", media_collection_path(series, saga: @saga.id, return_url: origin, temporada: "1", anchor: "episode-#{first.id}")
    assert_select ".video-episodes a[href=?]", media_item_path(second, reproducir: 1, **context)
    assert_select ".video-tools > a[href=?]", media_item_path(second, reproducir: 1, **context)

    @saga.members.find_by!(media_item: first).update!(decision: "excluded")
    get media_collection_path(series, temporada: "1", **context)
    assert_select ".episode-card[href=?]", media_item_path(first)
    assert_select ".detail-actions a[href=?]", media_item_path(first, reproducir: 1, desde_serie: 1, temporada: "1")
    assert_select ".saga-episode-play", count: 0
  end

  test "saga series links preserve requested seasons independently and never duplicate chapters" do
    series = @saga.members.find_by!(role: "series").entry
    original = series.available_items.find_by!(season: 1)
    other = series.dup
    other.update!(title: "Otra serie", relative_path: "Anime/Other")
    other_episode = original.dup
    other_episode.update!(title: "Otra serie episodio", media_collection: other, relative_path: "Anime/Other/S01E01.mp4")
    special = original.dup
    special.update!(title: "Especial", season: 0, episode: 1, relative_path: "Anime/Orbit/S00E01.mp4")
    @saga.members.create!(role: "series", media_collection: other, evidence: "manual")
    @saga.members.create!(role: "episode", media_item: other_episode, evidence: "manual")
    @saga.members.create!(role: "episode", media_item: special, evidence: "manual")
    get catalog_saga_path(@saga, seccion: "series-#{other.id}-season-1")
    assert_response :success
    assert_select ".episode-list, select[name=seccion]", count: 0
    assert_select "section[aria-labelledby=saga-series-title] .media-card", count: 2
    assert_select ".media-card[href=?]", media_collection_path(other, saga: @saga.id, seccion: "series-#{other.id}-season-1")
    get media_collection_path(other, saga: @saga.id, seccion: "series-#{other.id}-season-1")
    assert_select "select[name=temporada] option[selected][value='1']"
    assert_select ".episode-card[href^=?]", "#{media_item_path(other_episode)}?"
    assert_select ".episode-card[href^=?]", "#{media_item_path(original)}?", count: 0
    get media_collection_path(series, saga: @saga.id, seccion: "series-#{series.id}-season-0")
    assert_select ".episode-card[href^=?]", "#{media_item_path(special)}?"
    get catalog_saga_path(@saga, seccion: "bad")
    assert_select ".episode-list", count: 0
    assert_select ".media-card[href=?]", media_collection_path(series, saga: @saga.id)

  end

  test "movie-only sagas remain a film grid without episode selector" do
    films = CatalogSaga.create!(source_key: @source.key, root_path: "Películas/Puros", title: "Sólo películas")
    films.members.create!(role: "movie", media_item: @saga.members.find_by!(role: "movie").entry, evidence: "manual")
    item = films.members.find_by!(role: "movie").entry
    films.members.create!(role: "movie", media_item: MediaItem.in_source(@source).find_by!(relative_path: "Películas/Otra.mp4"), evidence: "manual")
    @reader.media_activities.create!(media_item: item, position: 25, duration: 100, played_at: Time.current)
    get catalog_saga_path(films)
    assert_response :success
    assert_select "#saga-primary-play, .saga-play", count: 0
    assert_select ".media-grid .media-card[data-remote-focus=true]", count: 1
    assert_select "select[name=seccion]", count: 0
    assert_select ".episode-list", count: 0
    assert_select ".media-grid .media-card", count: 2
  end

  test "the series detail lists available visible saga films once and keeps episodes and saga links" do
    series = @saga.members.find_by!(role: "series").entry
    film = @saga.members.find_by!(role: "movie").entry
    other = MediaItem.in_source(@source).find_by!(relative_path: "Películas/Otra.mp4")
    @saga.members.create!(media_item: other, role: "movie", evidence: "manual", decision: "included")
    second_saga = CatalogSaga.create!(source_key: @source.key, root_path: "Anime/Other saga", title: "Otra saga")
    second_saga.members.create!(media_collection: series, role: "series", evidence: "manual")
    second_saga.members.create!(media_item: film, role: "movie", evidence: "manual")
    excluded = other.dup
    excluded.update!(title: "Excluida", relative_path: "Anime/Orbit/Películas/Excluida.mp4")
    @saga.members.create!(media_item: excluded, role: "movie", evidence: "manual", decision: "excluded")
    missing = other.dup
    missing.update!(title: "No disponible", relative_path: "Anime/Orbit/Películas/No disponible.mp4", available: false)
    @saga.members.create!(media_item: missing, role: "movie", evidence: "manual")
    hidden_saga = CatalogSaga.create!(source_key: @source.key, root_path: "Anime/Hidden", title: "Oculta")
    hidden_saga.members.create!(media_collection: series, role: "series", evidence: "manual", decision: "excluded")
    hidden_film = other.dup
    hidden_film.update!(title: "Oculta", relative_path: "Anime/Hidden/Oculta.mp4")
    hidden_saga.members.create!(media_item: hidden_film, role: "movie", evidence: "manual")
    foreign = other.dup
    foreign.update!(title: "Otro origen", relative_path: "Anime/Orbit/Películas/Foreign.mp4")
    @saga.members.create!(media_item: foreign, role: "movie", evidence: "manual")
    foreign.update_columns(source_key: "other")
    # No NAS access or automatic inference is needed to render a persisted saga.
    FileUtils.rm_rf(@root)
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
      get media_collection_path(series, temporada: 1)
      assert_response :success
      assert_select "a[href='#series-saga-films-title']", text: "Películas de la saga"
      assert_select "section[aria-labelledby=series-saga-films-title] .media-grid" do
        assert_select ".media-card.media-movie", count: 2
        assert_select ".media-card[href=?]", media_item_path(film), count: 1
        assert_select ".media-card[href=?]", media_item_path(other), count: 1
        assert_select ".media-card img[src=?]", media_art_path(film, poster: 1)
      end
      assert_select ".season-episode-list .episode-card", count: 1
      assert_select ".detail-actions a[href=?]", catalog_saga_path(@saga, return_url: media_collection_path(series, temporada: "1"))
      assert_select ".imdb-episode-disclosure", count: 0
      assert_select "a[href=?]", media_item_path(excluded), count: 0
      assert_select "a[href=?]", media_item_path(missing), count: 0
      assert_select "a[href=?]", media_item_path(hidden_film), count: 0
      assert_select "a[href=?]", media_item_path(foreign), count: 0
      get media_collection_path(series, temporada: 2)
      assert_select "section[aria-labelledby=series-saga-films-title] .media-card", count: 2
    end
  end

  test "series without visible saga films has no empty section or shortcut" do
    series = @saga.members.find_by!(role: "series").entry
    @saga.members.find_by!(role: "movie").update!(decision: "excluded")
    get media_collection_path(series)
    assert_response :success
    assert_select "#series-saga-films-title", count: 0
    assert_select "a[href='#series-saga-films-title']", count: 0
    assert_select ".season-episode-list .episode-card", count: 1
  end

  test "only protected administration can correct members and add an explicit work from the same source" do
    get edit_catalog_saga_path(@saga)
    assert_response :forbidden
    patch catalog_saga_path(@saga), params: { title: "Bad" }
    assert_response :forbidden
    post regenerate_catalog_saga_path(@saga)
    assert_response :forbidden

    post sign_in_path, params: { profile_id: @admin.id, password: "synthetic-password" }
    get edit_catalog_saga_path(@saga)
    assert_response :success
    assert_select "input[name=title]"
    excluded = @saga.members.find_by!(role: "movie")
    new_entry = MediaItem.in_source(@source).find_by!(relative_path: "Películas/Otra.mp4")
    patch catalog_saga_path(@saga), params: { title: "Orbit confirmado", summary: "Texto confirmado",
      exclude: [excluded.reference], add_reference: media_item_path(new_entry), add_role: "movie" }
    assert_redirected_to catalog_saga_path(@saga)
    follow_redirect!
    assert_select "h1", text: "Orbit confirmado"
    assert_select ".detail-description", text: "Texto confirmado"
    assert_select ".media-card[href^=?]", "#{media_item_path(new_entry)}?"
    assert_select ".media-card[href^=?]", "#{media_item_path(excluded.entry)}?", count: 0

    post sign_in_path, params: { profile_id: @reader.id }
    get media_item_path(new_entry)
    assert_response :success
    assert_select "a[href=?]", catalog_saga_path(@saga, return_url: media_item_path(new_entry)), count: 0
    assert_equal "included", @saga.members.find_by!(media_item_id: new_entry.id).decision
  end

  test "a saga cannot leak another source" do
    other = CatalogSaga.create!(source_key: "other", root_path: "Anime/Foreign", title: "Foreign")
    get catalog_saga_path(other)
    assert_response :not_found
  end
end
