require "test_helper"
require "tmpdir"

class MoviePreferencesTest < ActionDispatch::IntegrationTest
  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("movie-preferences")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    %w[Películas/Nebula.mp4 Películas/Orbit.mp4 Series/Synthetic/S01E01.mp4].each do |name|
      file = Pathname(@root).join(name)
      file.dirname.mkpath
      file.write("synthetic")
    end
    LibraryScan.new(@source).call
    @movie = MediaItem.in_source(@source).find_by!(title: "Nebula")
    @other = MediaItem.in_source(@source).find_by!(title: "Orbit")
    @episode = MediaItem.in_source(@source).find_by!(kind: "episode")
    @movie.update!(genres: ["Drama"])
    @other.update!(genres: ["Drama"])
    @ana = Profile.create!(name: "Ana")
    @beto = Profile.create!(name: "Beto")
    post sign_in_path, params: { profile_id: @ana.id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    FileUtils.rm_rf(@root)
  end

  test "toggle mutually exclusive reactions and maintain independent rating and history" do
    activity = @ana.media_activities.create!(media_item: @movie, favorite: true, rating: 4, position: 21, duration: 100, played_at: Time.current)
    assert_preference "like", reaction: "liked"
    assert_preference "dislike", reaction: "disliked"
    assert_preference "dislike", reaction: nil
    assert_preference "like", reaction: "liked"
    assert_preference "like", reaction: nil
    activity.reload
    assert activity.favorite?
    assert_equal 4, activity.rating
    assert_equal 21, activity.position
    assert activity.played_at

    assert_preference "like", reaction: "liked", movie: @other
    fresh = @ana.media_activities.find_by!(media_item: @other)
    assert_nil fresh.played_at
    assert_nil fresh.completed_at
    assert_equal 0, fresh.position
    assert_equal 0, ProfileStatistics.new(@ana).completed_movies
  end

  test "hidden movies disappear only from own profile discovery and are restored without deleting history" do
    activity = @ana.media_activities.create!(media_item: @movie, favorite: true, position: 21, duration: 100, played_at: Time.current)
    @beto.media_activities.create!(media_item: @movie, favorite: true, position: 22, duration: 100, played_at: Time.current)
    assert_visible_in_discovery
    assert_preference "hide", hidden: true
    assert_equal activity.id, @ana.media_activities.find_by!(media_item: @movie).id
    assert activity.reload.favorite?
    assert_equal 21, activity.position
    assert MediaItem.exists?(@movie.id)
    assert Pathname(@root).join(@movie.relative_path).file?

    assert_hidden_in_discovery
    get media_item_path(@movie)
    assert_response :success
    get hidden_movies_profiles_path
    assert_response :success
    assert_select "a[href=?]", media_item_path(@movie)
    assert_select "form[action=?]", movie_preference_path(@movie), count: 1

    second = open_session
    second.post sign_in_path, params: { profile_id: @beto.id }
    second.get browse_path(tipo: "movies")
    second.assert_select ".media-card[href=?]", media_item_path(@movie), minimum: 1
    second.get hidden_movies_profiles_path
    second.assert_select "form[action=?]", movie_preference_path(@movie), count: 0

    assert_preference "restore", hidden: false
    assert_visible_in_discovery
    assert_equal activity.id, @ana.media_activities.find_by!(media_item: @movie).id
  end

  test "hidden movies are excluded from saga presentation and shared section inventory stays unchanged" do
    saga = CatalogSaga.create!(source_key: @source.key, root_path: "Películas/Synthetic saga", title: "Synthetic saga")
    saga.members.create!(media_item: @movie, role: "movie", decision: "included", evidence: "manual")
    saga.members.create!(media_item: @other, role: "movie", decision: "included", evidence: "manual")
    inventory = -> { CatalogSectionInventory.new(source_key: @source.key, surface: "movies", locale: "es", period: Date.current.beginning_of_month).signature }
    before = inventory.call
    get catalog_saga_path(saga)
    assert_response :success
    assert_select "#saga-movie_media_item_#{@movie.id}", minimum: 1
    assert_preference "hide", hidden: true
    get catalog_saga_path(saga)
    assert_response :success
    assert_select "#saga-movie_media_item_#{@movie.id}", count: 0
    assert_select "#saga-movie_media_item_#{@other.id}", minimum: 1
    assert_equal 2, saga.members.count
    assert_equal before, inventory.call

    assert_preference "hide", hidden: true, movie: @other
    get catalog_sagas_path
    assert_select "a[href=?]", catalog_saga_path(saga), count: 0
    get catalog_saga_path(saga)
    assert_response :success
    assert_select "#saga-primary-play", count: 0
  end

  test "shared saved composition never reexposes hidden movie and remains identical for another profile" do
    catalog = HomeCatalog.new(items: MediaItem.in_source(@source), collections: MediaCollection.in_source(@source), source_key: @source.key)
    shelf = CatalogSectionShelves.home(catalog: catalog).shelves.find { |candidate| candidate.entries.include?(@movie) && candidate.entries.include?(@other) }
    plan = CatalogSectionPlan.create!(source_key: @source.key, surface: "home", locale: "es", period: Date.current.beginning_of_month,
      state: "completed", published_payload: { "sections" => [{ "key" => shelf.key, "variant" => "featured_grid",
        "entries" => [CatalogSectionShelves.reference(@movie), CatalogSectionShelves.reference(@other)] }] },
      published_signature: "a" * 64, published_model: "gpt-6.3-astra", generated_at: Time.current)
    payload = plan.published_payload.deep_dup
    get catalog_home_path
    assert_select ".catalog-grid--featured_grid > .media-card-shell:first-child .media-card[href=?]", media_item_path(@movie)
    assert_preference "hide", hidden: true
    get catalog_home_path
    assert_select ".media-card[href=?]", media_item_path(@movie), count: 0
    assert_select ".catalog-grid--featured_grid .media-card[href=?]", media_item_path(@other)
    second = open_session
    second.post sign_in_path, params: { profile_id: @beto.id }
    second.get catalog_home_path
    second.assert_select ".catalog-grid--featured_grid > .media-card-shell:first-child .media-card[href=?]", media_item_path(@movie)
    assert_equal payload, plan.reload.published_payload
  end

  test "browser submits hide, profile restoration and explicit hidden movie link with no history change" do
    patch movie_preference_path(@movie), params: { operation: "hide", profile_id: @ana.id }
    assert_redirected_to browse_path(tipo: "movies", carpeta: "Películas")
    get profiles_path
    assert_select "a[href=?]", hidden_movies_profiles_path
    get hidden_movies_profiles_path
    assert_select "a[href=?]", media_item_path(@movie)
    @movie.update!(available: false)
    get hidden_movies_profiles_path
    assert_select "a[href=?]", media_item_path(@movie), count: 0
    patch movie_preference_path(@movie), params: { operation: "restore", profile_id: @ana.id, from: "profile" }
    assert_redirected_to hidden_movies_profiles_path
    assert_not @ana.media_activities.find_by!(media_item: @movie).movie_hidden?
    assert_nil @ana.media_activities.find_by!(media_item: @movie).played_at
  end

  test "hide redirects to the actual indexed category and thumbs stay on the detail" do
    %w[Anime Documentales].each do |folder|
      file = Pathname(@root).join(folder, "Standalone film.mp4")
      file.dirname.mkpath
      file.write("synthetic")
    end
    LibraryScan.new(@source).call
    %w[Anime Documentales].each do |folder|
      # Some folder scanners classify a standalone video separately; the
      # preference endpoint applies only to indexed movie works.
      movie = MediaItem.in_source(@source).find_by!(category: folder)
      movie.update!(kind: "movie")
      patch movie_preference_path(movie), params: { operation: "like", profile_id: @ana.id }
      assert_redirected_to media_item_path(movie)
      patch movie_preference_path(movie), params: { operation: "hide", profile_id: @ana.id, return_url: "https://example.invalid" }
      destination = folder == "Anime" ? browse_path(tipo: "movies", carpeta: "Películas", categoria: "Anime") : browse_path(carpeta: folder)
      assert_redirected_to destination
      follow_redirect!
      assert_response :success
      assert_select ".media-card[href=?]", media_item_path(movie), count: 0
    end
  end

  test "invalid target, operation, stale submitted profile and revoked session cannot write" do
    assert_no_difference "MediaActivity.count" do
      patch movie_preference_path(@episode.id + 1000000), params: { operation: "hide", profile_id: @ana.id }, as: :json
      assert_response :not_found
      patch movie_preference_path(@movie), params: { operation: "delete", profile_id: @ana.id }, as: :json
      assert_response :unprocessable_content
      patch movie_preference_path(@movie), params: { operation: "hide", profile_id: @beto.id }, as: :json
      assert_response :forbidden
      post sign_in_path, params: { profile_id: @beto.id }
      patch movie_preference_path(@movie), params: { operation: "hide", profile_id: @ana.id }, as: :json
      assert_response :forbidden
      @beto.update!(password: "synthetic-password")
      patch movie_preference_path(@movie), params: { operation: "hide", profile_id: @beto.id }, as: :json
      assert_response :unauthorized
    end
  end

  private

  def assert_preference(operation, reaction: nil, hidden: false, movie: @movie)
    patch movie_preference_path(movie), params: { operation: operation, profile_id: @ana.id }, as: :json
    assert_response :success
    assert_equal({ "reaction" => reaction, "hidden" => hidden }, JSON.parse(response.body))
  end

  def assert_visible_in_discovery
    [catalog_home_path, browse_path(tipo: "movies"), catalog_search_path(q: "Nebula"), favorites_path].each do |path|
      get path
      assert_response :success
      assert_select "a.media-card[href=?]", media_item_path(@movie), minimum: 1
    end
    get media_item_path(@other)
    assert_select "a.media-card[href=?]", media_item_path(@movie), minimum: 1
  end

  def assert_hidden_in_discovery
    [catalog_home_path, browse_path(tipo: "movies"), catalog_search_path(q: "Nebula"), favorites_path, media_item_path(@other)].each do |path|
      get path
      assert_response :success
      assert_select "a.media-card[href=?]", media_item_path(@movie), count: 0
    end
  end
end
