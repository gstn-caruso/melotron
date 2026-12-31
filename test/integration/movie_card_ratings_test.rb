require "test_helper"

class MovieCardRatingsTest < ActionDispatch::IntegrationTest
  setup do
    @source = MediaSource.new
    @ana = Profile.create!(name: "Ana")
    @luz = Profile.create!(name: "Luz")
    @sol = Profile.create!(name: "Sol")
    @own = movie("Propia")
    @public = movie("Pública")
    @unrated = movie("Sin valoración")
    @unrated.update!(imdb_rating: 8.5)
    @ana.media_activities.create!(media_item: @unrated, rating: 4.5)
    @ana.media_activities.create!(media_item: @own, favorite: true)
    @own.rate_by(@ana, 3.5)
    @own.rate_by(@luz, 1)
    @public.rate_by(@luz, 2)
    @public.rate_by(@sol, 5)
    @series = MediaCollection.create!(id: @own.id, source_key: @source.key, kind: "series", category: "Series", title: "Serie",
      relative_path: "Series/Serie", search_text: "serie", scan_token: "test")
    @series.rate_by(@ana, 5)
    post sign_in_path, params: { profile_id: @ana.id }
  end

  test "movie browse shows personal rating first, public average otherwise, without placeholders or nested controls" do
    queries = []
    subscriber = ->(_name, _start, _finish, _id, payload) { queries << payload[:sql] if payload[:sql].include?('FROM "media_ratings"') }
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
      get browse_path, params: { tipo: "movies", vista: "all" }
    end
    assert_response :success
    assert_rating @own, "Tu valoración: 3,5/5", [100, 100, 100, 50, 0]
    assert_rating @public, "Promedio Melotron: 3,5/5 (2 puntajes)", [100, 100, 100, 50, 0]
    assert_favorite @own
    assert_no_favorite @public
    assert_no_favorite @unrated
    assert_select ".media-card[href=?] .card-rating", media_item_path(@unrated), count: 0
    assert_equal 1, queries.size, "ratings must be fetched as a batch, not once per movie"
    assert_equal 4, MediaRating.where(media_item_id: [@own.id, @public.id]).count

    get favorites_path
    assert_response :success
    assert_select ".media-card[href=?]", media_item_path(@own), count: 1
    assert_select ".card-favorite .favorite-button[aria-pressed=true]", count: 1
    assert_no_favorite @own

    post sign_in_path, params: { profile_id: @luz.id }
    get browse_path, params: { tipo: "movies", vista: "all" }
    assert_rating @own, "Tu valoración: 1/5", [100, 0, 0, 0, 0]
    assert_rating @public, "Tu valoración: 2/5", [100, 100, 0, 0, 0]
    assert_no_favorite @own
    assert_no_favorite @public
    get browse_path, params: { tipo: "series", vista: "all" }
    assert_select ".media-series .card-rating", count: 0
  end

  test "IMDb badge is independent of Melotron stars and excludes missing and rejected scores" do
    @own.create_imdb_title_match!(imdb_id: "tt9876543", media_identity: @own.imdb_identity, rating: 8.2)
    @unrated.update!(imdb_id: "tt1234567")
    @unrated.imdb_match_decisions.create!(imdb_id: "tt1234567", media_identity: @unrated.imdb_match_identity, status: "rejected")
    imdb_only = movie("Sólo IMDb")
    imdb_only.create_imdb_title_match!(imdb_id: "tt9876544", media_identity: imdb_only.imdb_identity, rating: 7.4)
    get browse_path, params: { tipo: "movies", vista: "all" }
    assert_response :success
    assert_select ".media-card[href=?] .card-image > .card-imdb-rating[role=img][aria-label=?]", media_item_path(@own), "IMDb 8,2 sobre 10", count: 1 do
      assert_select ".imdb-mark", text: "IMDb"
      assert_select "strong", text: "8,2"
    end
    assert_rating @own, "Tu valoración: 3,5/5", [100, 100, 100, 50, 0]
    assert_select ".media-card[href=?] .card-imdb-rating", media_item_path(@public), count: 0
    assert_select ".media-card[href=?] .card-imdb-rating", media_item_path(@unrated), count: 0
    assert_select ".media-card[href=?] .card-imdb-rating[aria-label=?] strong", media_item_path(imdb_only), "IMDb 7,4 sobre 10", text: "7,4", count: 1
    assert_select ".media-card[href=?] .card-rating", media_item_path(imdb_only), count: 0
  end

  test "thematic home and category preserve rating visibility" do
    previously = ENV["MELOTRON_HOME_THEMES_ENABLED"]
    ENV["MELOTRON_HOME_THEMES_ENABLED"] = "1"
    [@own, @public, @unrated].each { |entry| HomeTheme.record(entry, key: "power", source: "editorial_review") }
    [catalog_home_path, catalog_home_path(categoria: "power")].each do |path|
      get path
      assert_response :success
      assert_rating @own, "Tu valoración: 3,5/5", [100, 100, 100, 50, 0]
      assert_rating @public, "Promedio Melotron: 3,5/5 (2 puntajes)", [100, 100, 100, 50, 0]
      assert_favorite @own
      assert_no_favorite @public
      assert_select ".media-card[href=?] .card-rating", media_item_path(@unrated), count: 0
    end
  ensure
    ENV["MELOTRON_HOME_THEMES_ENABLED"] = previously
  end

  test "saga movie cards share ratings and a non-movie member does not" do
    saga = CatalogSaga.create!(source_key: @source.key, root_path: "Saga", title: "Saga")
    saga.members.create!(media_item: @own, role: "movie", evidence: "manual", decision: "included")
    saga.members.create!(media_item: @public, role: "movie", evidence: "manual", decision: "included")
    saga.members.create!(media_collection: @series, role: "series", evidence: "manual", decision: "included")
    get catalog_saga_path(saga)
    assert_response :success
    assert_select ".media-movie .card-rating[aria-label=?]", "Tu valoración: 3,5/5", count: 1
    assert_select ".media-movie .card-rating[aria-label=?]", "Promedio Melotron: 3,5/5 (2 puntajes)", count: 1
    assert_select ".media-series .card-rating", count: 0
    assert_select ".media-movie .card-image > .card-favorite-indicator", count: 1
    assert_select ".media-movie .card-heading > .card-favorite-indicator", count: 0
  end

  test "batch lookup keys distinguish entries that share a numeric id" do
    assert_equal @own.id, @series.id
    scores = MovieCardScores.new([@own, @series], profile: @ana)
    assert_equal 3.5, scores.melotron(@own).value
    assert_nil scores.melotron(@series)
  end

  test "minimum historical half star and five full stars render without numeric text" do
    @own.rate_by(@ana, 0.5)
    @public.rate_by(@ana, 5)
    get browse_path, params: { tipo: "movies", vista: "all" }
    assert_response :success
    assert_rating @own, "Tu valoración: 0,5/5", [50, 0, 0, 0, 0]
    assert_rating @public, "Tu valoración: 5/5", [100, 100, 100, 100, 100]
  end

  private

  def assert_favorite(entry)
    assert_select ".media-card[href=?] .card-image > .card-favorite-indicator", media_item_path(entry), count: 1 do
      assert_select "svg[width=20][height=20][aria-hidden=true]", count: 1
      assert_select ".sr-only", text: I18n.t("ui.favorite")
      assert_select "button, input, a", count: 0
    end
    assert_select ".media-card[href=?] .card-heading > .card-favorite-indicator", media_item_path(entry), count: 0
  end

  def assert_no_favorite(entry)
    assert_select ".media-card[href=?] .card-favorite-indicator", media_item_path(entry), count: 0
  end

  def movie(title)
    MediaItem.create!(source_key: @source.key, relative_path: "#{title}.mp4", kind: "movie", category: "Películas",
      title: title, search_text: MediaText.normalize(title), scan_token: "test", byte_size: 1, file_modified_at: Time.current)
  end

  def assert_rating(movie, label, fill_percentages)
    assert_select ".media-card[href=?] .card-heading > .card-rating[role=img][title=?][aria-label=?]", media_item_path(movie), label, label, count: 1 do |elements|
      assert_equal fill_percentages, elements.first.css(".card-rating-star").map { |star| star["style"][/\d+/].to_i }
      assert_select "button, input, a", count: 0
      assert_equal "", elements.first.text.strip
    end
  end
end
