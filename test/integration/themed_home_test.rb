require "test_helper"

class ThemedHomeTest < ActionDispatch::IntegrationTest
  setup do
    @flag = ENV["MELOTRON_HOME_THEMES_ENABLED"]
    ENV["MELOTRON_HOME_THEMES_ENABLED"] = "1"
    @source = MediaSource.new
    @profile = Profile.create!(name: "Theme fixture")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown { ENV["MELOTRON_HOME_THEMES_ENABLED"] = @flag }

  test "main page displays each work once, excludes audio and concerts, retains only one continuing chapter per series" do
    film = item("movie", "Películas", "Film")
    film.update!(genres: ["Drama", "Crime"])
    film.create_file_metadata!(byte_size: film.byte_size, file_modified_at: film.file_modified_at,
      data: { "format" => { "duration" => "8280" } })
    documentary = item("video", "Documental", "Documentary")
    concert = item("video", "Recitales", "Concert")
    audio = item("track", "Música", "Track")
    series = MediaCollection.create!(source_key: @source.key, kind: "series", category: "Anime", title: "Series",
      relative_path: "Anime/Series", search_text: "series", scan_token: "test")
    first = item("episode", "Anime", "One", collection: series)
    second = item("episode", "Anime", "Two", collection: series)
    @profile.media_activities.create!(media_item: first, position: 12, duration: 100, played_at: 2.minutes.ago)
    @profile.media_activities.create!(media_item: second, position: 18, duration: 100, played_at: 1.minute.ago)
    saga = CatalogSaga.create!(source_key: @source.key, root_path: "Anime/Saga", title: "Saga de prueba")
    saga.members.create!(media_item: film, role: "movie", evidence: "manual", decision: "included")
    saga.members.create!(media_collection: series, role: "series", evidence: "manual", decision: "included")
    HomeTheme.record(film, key: "power", source: "editorial_review")
    HomeTheme.record(series, key: "power", source: "editorial_review")
    get catalog_home_path
    assert_response :success
    assert_select "#continue-watching .media-card[href=?]", media_item_path(second), count: 1
    assert_select "#continue-watching .media-card[href=?]", media_item_path(first), count: 0
    assert_select "#home-sagas-title", text: "Sagas"
    assert_select "#home-sagas-title + .saga-grid a.media-card", count: 1
    assert_select "#home-sagas-title + .saga-grid a[href^=?]", catalog_saga_path(saga), count: 1
    assert_operator response.body.index('id="home-sagas-title"'), :<, response.body.index('id="category-power-title"')
    assert_select "#category-power-title", text: "Poder, ambición y lealtad"
    assert_select ".home-catalog .media-card[href=?]", media_item_path(film), count: 1 do
      assert_select ".card-meta.thematic-card-facts", count: 1 do
        assert_select ".theme-card-genre", text: "Drama"
        assert_select ".theme-card-duration", text: "2 h 18 min"
      end
    end
    assert_select ".home-catalog .media-card[href=?]", media_collection_path(series), count: 0
    assert_select "#category-other-title", text: "Otras"
    assert_select ".home-catalog .media-card[href=?]", media_item_path(documentary), count: 1 do
      assert_select ".thematic-card-facts", count: 0
    end
    assert_select ".home-catalog .media-card[href=?]", media_item_path(concert), count: 0
    assert_select ".home-catalog .media-card[href=?]", media_item_path(audio), count: 0
    get catalog_home_path(categoria: "power")
    assert_response :success
    assert_select ".media-card[href=?]", media_collection_path(series), count: 1
    assert_select ".media-card[href=?]", media_item_path(film), count: 1
  end

  test "Argentine cinema is a ranked special section alongside themes, without repeated cards" do
    high = item("movie", "Películas", "High")
    high.record_catalog_metadata("wikidata", { "countries" => ["Argentina"] })
    high.update!(imdb_rating: 9.1)
    low = item("movie", "Cine Argentino", "Low")
    low.update!(imdb_rating: 6.1)
    tie = item("movie", "Cine Argentino", "A tie")
    tie.update!(imdb_rating: 6.1)
    unknown = item("movie", "Cine Argentino", "Unknown")
    spanish = item("movie", "Películas", "En español")
    spanish.update!(nfo_metadata: { "countries" => ["Spain"] })
    corrected = item("movie", "Cine Argentino", "Corrected")
    corrected.store_manual_metadata!("countries" => ["Chile"])
    excluded = item("movie", "Cine Argentino", "Excluded")
    HomeTheme.exclude(excluded, reason: "bonus", source: "editorial_review")
    hidden = item("movie", "Cine Argentino", "Hidden")
    ProfileMoviePreferences.new(@profile).update!(hidden, "hide")
    pinned = item("movie", "Cine Argentino", "Pinned")
    @profile.media_activities.create!(media_item: pinned, position: 12, duration: 100, played_at: Time.current)
    [high, low, tie, unknown, spanish, corrected].each { |entry| HomeTheme.record(entry, key: "power", source: "editorial_review") }
    get catalog_home_path
    assert_response :success
    assert_equal ["High", "A tie", "Low", "Unknown"], css_select('[aria-labelledby="category-argentine_cinema-title"] .card-title').map(&:text)
    assert_select '[aria-labelledby="category-power-title"] .card-title', text: "En español"
    assert_select '[aria-labelledby="category-power-title"] .card-title', text: "Corrected"
    assert_select ".home-catalog .media-card[href=?]", media_item_path(high), count: 1
    assert_select "#continue-watching .media-card[href=?]", media_item_path(pinned), count: 1
    assert_select ".home-catalog .media-card[href=?]", media_item_path(pinned), count: 0
    assert_select "a#category-argentine_cinema-all[href=?]", catalog_home_path(categoria: "argentine_cinema")
    get catalog_home_path(categoria: "argentine_cinema")
    assert_response :success
    assert_equal ["High", "A tie", "Low", "Pinned", "Unknown"], css_select(".media-grid .card-title").map(&:text)
    get catalog_home_path(categoria: "todo")
    assert_select ".media-card[href=?]", media_item_path(high), count: 1
  end

  private

  def item(kind, category, title, collection: nil)
    MediaItem.create!(source_key: @source.key, kind: kind, category: category, title: title,
      relative_path: "#{category}/#{title}.mp4", search_text: title, scan_token: "test", byte_size: 1,
      file_modified_at: Time.current, media_collection: collection)
  end
end
