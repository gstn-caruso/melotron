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

  test "saga cards retain the active top navigation of their actual catalogue origin and nested detail" do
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
    origins = { catalog_home_path => "Inicio", browse_path(carpeta: "Anime") => "Anime",
      browse_path(tipo: "movies", carpeta: "Películas") => "Películas",
      browse_path(tipo: "series", carpeta: "Series") => "Series",
      catalog_home_path(categoria: "2020") => "Películas",
      catalog_home_path(categoria: HomeCatalog.folder_key("Anime")) => "Anime" }
    origins.each do |origin, label|
      get origin
      assert_response :success
      assert_select ".main-nav [aria-current]", text: label, count: 1
      card = css_select("a#catalog_saga_#{@saga.id}").first
      assert card, "expected actual saga card on #{origin}"
      get card["href"]
      assert_response :success
      assert_select '.main-nav [aria-current="location"]', text: label, count: 1
      back = css_select(".saga-overview .back-link").first
      assert_equal "#{origin}#catalog_saga_#{@saga.id}", back["href"]
      detail = css_select("a.saga-series-link").first
      get detail["href"]
      assert_response :success
      assert_select '.main-nav [aria-current="location"]', text: label, count: 1
      assert_select ".detail-overview .back-link[href^=?]", catalog_saga_path(@saga), count: 1
    end
    get catalog_saga_path(@saga)
    assert_select ".main-nav [aria-current]", text: "Anime", count: 1
    get catalog_saga_path(@saga, return_url: media_collection_path(series))
    assert_select ".main-nav [aria-current]", text: "Anime", count: 1
    get catalog_saga_path(@saga, return_url: media_item_path(movie))
    assert_select ".main-nav [aria-current]", text: "Películas", count: 1
    get catalog_saga_path(@saga, return_url: "//example.invalid")
    assert_select ".main-nav [aria-current]", text: "Anime", count: 1
    get catalog_saga_path(@saga, return_url: "/explorar?carpeta=Inventada")
    assert_select ".main-nav [aria-current]", text: "Anime", count: 1
    get catalog_saga_path(@saga, return_url: "/inicio?categoria=2020", nav_section: HomeCatalog.folder_key("Inventada"))
    assert_select ".main-nav [aria-current]", text: "Inicio", count: 1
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
      assert_select ".saga-overview .detail-cover img", count: 0
      series = @saga.members.find_by!(role: "series").entry
      first = @saga.members.find_by!(role: "episode", media_item: series.available_items.find_by!(season: 1)).entry
      second = @saga.members.find_by!(role: "episode", media_item: series.available_items.find_by!(season: 2)).entry
      ova = @saga.members.find_by!(role: "ova").entry
      extra = @saga.members.find_by!(role: "extra").entry
      film = @saga.members.find_by!(role: "movie").entry
      assert_select 'select[name=seccion][aria-controls=saga-episode-results] option[selected]', text: "Temporada 1"
      assert_select 'ol#saga-episode-results.episode-list', count: 1
      assert_select 'select[name=seccion] option', count: 4
      assert_select 'select[name=seccion] option[value=ova]', text: "OVA / OAD"
      assert_select 'select[name=seccion] option[value=extra]', text: "Extras"
      assert_select ".episode-list", count: 1
      assert_select ".episode-card[href^=?]", "#{media_item_path(first)}?"
      assert_select ".episode-card[href^=?]", "#{media_item_path(second)}?", count: 0
      assert_select ".episode-card[href^=?]", "#{media_item_path(ova)}?", count: 0
      assert_select ".episode-card[href^=?]", "#{media_item_path(extra)}?", count: 0
      assert_select ".media-grid[data-remote-grid] .media-card[href^=?]", "#{media_item_path(film)}?"
      assert_select ".saga-series-link", count: 1
      assert_select ".media-grid .media-card img", count: 0
      assert_select ".episode-card img", count: 0

      { "series-#{series.id}-season-2" => second, "ova" => ova, "extra" => extra }.each do |key, entry|
        get catalog_saga_path(@saga, seccion: key)
        assert_response :success
        assert_select "select[name=seccion] option[selected][value=?]", key
        assert_select ".episode-list", count: 1
        assert_select ".episode-card", count: 1
        assert_select ".episode-card[href^=?]", "#{media_item_path(entry)}?"
        assert_select ".media-grid .media-card[href^=?]", "#{media_item_path(film)}?"
      end
      assert_select "a[href=?]", edit_catalog_saga_path(@saga), count: 0
    end
  end

  test "saga plays the selected work directly and preserves a safe context through details and return" do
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
    assert_select ".saga-play[href=?]", media_item_path(second, reproducir: 1, **context), text: /Continuar/
    assert_select ".saga-series-link", text: "Ficha de la serie"
    assert_select ".saga-series-link.button-primary", count: 0
    assert_select 'input[name=return_url][value=?]', origin
    assert_select ".episode-card[href=?]", media_item_path(second, **context)
    assert_select ".saga-episode-play[href=?]", media_item_path(second, reproducir: 1, **context)
    assert_select ".episode-card[href=?]", media_item_path(first, **context), count: 0

    get media_item_path(second, **context)
    assert_response :success
    assert_select ".detail-overview .back-link[data-remote-return-exact][href=?]", catalog_saga_path(@saga, seccion: section, return_url: origin, anchor: "episode-#{second.id}")
    assert_select ".detail-actions a[href=?]", media_item_path(second, reproducir: 1, **context)
    assert_select ".detail-actions a[href=?]", catalog_saga_path(@saga), count: 0
    patch media_watch_activity_path(second, **context), params: { operation: "watched" }
    assert_redirected_to media_item_path(second, **context, anchor: "watch-status")
    assert @reader.media_activities.find_by!(media_item: second).watched?
    post media_discussion_comments_path(tipo: "titulo", id: second.id, **context), params: { feedback: { rating: "4" } }
    assert_redirected_to media_item_path(second, **context, anchor: "comunidad")
    get media_collection_path(series, **context)
    assert_response :success
    assert_select ".detail-overview .back-link[href=?]", catalog_saga_path(@saga, seccion: section, return_url: origin, anchor: "saga-episode-section")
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
    assert_select ".imdb-episode-cell[href=?]", media_item_path(second, **context)
    assert_select ".detail-overview .back-link[href=?]", catalog_saga_path(@saga, **first_context.except(:saga), anchor: "saga-episode-section")
    get media_item_path(first, **context)
    assert_select ".detail-overview .back-link[href=?]", catalog_saga_path(@saga, **first_context.except(:saga), anchor: "episode-#{first.id}")
    get media_item_path(first, reproducir: 1, **context)
    assert_select ".video-back[data-remote-return-exact][href=?]", catalog_saga_path(@saga, **first_context.except(:saga), anchor: "episode-#{first.id}")
    assert_select ".video-episodes a[href=?]", media_item_path(second, reproducir: 1, **context)
    assert_select ".video-tools > a[href=?]", media_item_path(second, reproducir: 1, **context)

    @saga.members.find_by!(media_item: first).update!(decision: "excluded")
    get media_collection_path(series, temporada: "1", **context)
    assert_select ".episode-card[href=?]", media_item_path(first)
    assert_select ".detail-actions a[href=?]", media_item_path(first, reproducir: 1)
    assert_select ".saga-episode-play", count: 0
  end

  test "saga section keys distinguish series with the same season and retain specials and invalid fallback" do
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
    assert_select "select[name=seccion] option[selected]", text: "Otra serie · Temporada 1"
    assert_select ".episode-list", count: 1
    assert_select ".episode-card[href^=?]", "#{media_item_path(other_episode)}?"
    assert_select ".episode-card[href^=?]", "#{media_item_path(original)}?", count: 0
    get catalog_saga_path(@saga, seccion: "series-#{series.id}-season-0")
    assert_select "select[name=seccion] option[selected]", text: "Orbit · Especiales"
    assert_select ".episode-card[href^=?]", "#{media_item_path(special)}?"
    get catalog_saga_path(@saga, seccion: "bad")
    assert_select "select[name=seccion] option[selected][value=?]", "series-#{series.id}-season-1"
    assert_select ".episode-card[href^=?]", "#{media_item_path(original)}?"
  end

  test "movie-only sagas remain a film grid without episode selector" do
    films = CatalogSaga.create!(source_key: @source.key, root_path: "Películas/Puros", title: "Sólo películas")
    films.members.create!(role: "movie", media_item: @saga.members.find_by!(role: "movie").entry, evidence: "manual")
    item = films.members.find_by!(role: "movie").entry
    films.members.create!(role: "movie", media_item: MediaItem.in_source(@source).find_by!(relative_path: "Películas/Otra.mp4"), evidence: "manual")
    @reader.media_activities.create!(media_item: item, position: 25, duration: 100, played_at: Time.current)
    get catalog_saga_path(films)
    assert_response :success
    assert_select ".saga-play[href=?]", media_item_path(item, reproducir: 1, saga: films.id), text: /Continuar/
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
      assert_select ".imdb-episode-disclosure"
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
    assert_select "a[href=?]", catalog_saga_path(@saga, return_url: media_item_path(new_entry)), text: /Orbit confirmado/
    assert_equal "included", @saga.members.find_by!(media_item_id: new_entry.id).decision
  end

  test "a saga cannot leak another source" do
    other = CatalogSaga.create!(source_key: "other", root_path: "Anime/Foreign", title: "Foreign")
    get catalog_saga_path(other)
    assert_response :not_found
  end
end
