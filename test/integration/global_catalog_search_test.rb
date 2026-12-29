require "test_helper"
require "tmpdir"

class GlobalCatalogSearchTest < ActionDispatch::IntegrationTest
  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("global-catalog")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @film = item("Shared film", "movie", "Películas", search_text: "shared film")
    @series = collection("Shared series", "series", "Series")
    @album = collection("Shared album", "album", "Música")
    @episode = item("Shared episode", "episode", "Series", media_collection: @series)
    @track = item("Shared track", "track", "Música", media_collection: @album, artist: "Artista")
    @concert = item("Shared concert", "video", "Recitales")
    @video = item("Shared video", "video", "Documental")
    @credit_film = item("Otra película", "movie", "Películas", nfo_metadata: { credits: { director: [{ name: "Cláudia Núñez" }] } })
    @credit_album = collection("Otro álbum", "album", "Música")
    @credit_album.record_catalog_metadata("musicbrainz", { "credits" => { "performer" => [{ "name" => "Cláudia Núñez" }] } })
    @stale = collection("Viejo", "series", "Series")
    @stale.record_catalog_metadata("cinemeta", { "credits" => { "cast" => [{ "name" => "Cláudia Núñez" }] } })
    @stale.update!(title: "Título cambiado")
    @hidden = item("Shared unavailable", "movie", "Películas", available: false)
    post sign_in_path, params: { profile_id: Profile.create!(name: "Search profile").id }
  end

  teardown do
    FileUtils.rm_rf(@root)
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
  end

  test "the global lupa from a category starts unfiltered and distinct type groups link to each detail" do
    get browse_path(tipo: "movies", carpeta: "Películas")
    assert_select "#nav-search[href=?]", catalog_search_path(anchor: "catalog-search")
    get catalog_search_path
    assert_select ".catalog-filter-row form[role=search]", count: 1
    assert_select "select[data-catalog-filter][name=tipo] option[selected][value='']", count: 1
    assert_select ".media-card", count: 0
    get catalog_search_path(q: "shared")
    assert_response :success
    assert_equal 7, css_select(".media-card").size
    assert_select ".catalog-section h2", text: "Películas"
    assert_select ".catalog-section h2", text: "Series"
    assert_select ".catalog-section h2", text: "Álbumes"
    assert_select ".catalog-section h2", text: "Episodios"
    assert_select ".catalog-section h2", text: "Pistas"
    assert_select ".catalog-section h2", text: "Recitales"
    assert_select ".catalog-section h2", text: "Otros videos"
    [@film, @episode, @track, @concert, @video].each do |entry|
      assert_select ".media-card[href=?]", media_item_path(entry), count: 1
    end
    [@album, @series].each do |entry|
      assert_select ".media-card[href=?]", media_collection_path(entry), count: 1
    end
    assert_select ".media-card[data-remote-focus]", count: 1
    get catalog_search_path(q: "shared", tipo: "music")
    assert_select "select[name=tipo] option[selected][value=music]"
    assert_equal ["Shared album", "Shared track"], css_select(".media-card .card-title").map(&:text)
    assert_select "a[href=?]", catalog_search_path(q: "shared"), text: /Toda/
  end

  test "search focuses its first result, but an empty query or no matches focuses the search field" do
    get catalog_search_path
    assert_response :success
    assert_select "#catalog-search[data-remote-focus='true']"
    assert_select ".media-card[data-remote-focus]", count: 0

    get catalog_search_path(q: "shared")
    assert_response :success
    assert_select "#catalog-search[data-remote-focus]", count: 0
    assert_select ".media-card[data-remote-focus='true']", count: 1

    get catalog_search_path(q: "no matching title")
    assert_response :success
    assert_select "#catalog-search[data-remote-focus='true']"
    assert_select ".media-card[data-remote-focus]", count: 0
  end

  test "matches verified persisted credits with accents but excludes obsolete metadata and unavailable entries without touching source" do
    FileUtils.rm_rf(@root)
    get catalog_search_path(q: "claudia nunez")
    assert_response :success
    assert_select ".media-card[href=?]", media_item_path(@credit_film)
    assert_select ".media-card[href=?]", media_collection_path(@credit_album)
    assert_select ".media-card[href=?]", media_collection_path(@stale), count: 0
    assert_equal 2, css_select(".media-card").size
    get catalog_search_path(q: "%_")
    assert_select ".media-card", count: 0
  end

  test "legacy folder URL works and is explicit, without hidden inherited search fields" do
    get catalog_search_path(q: "shared", tipo: "movies", carpeta: "Películas")
    assert_equal [@film.title], css_select(".media-card .card-title").map(&:text)
    assert_select ".search-context", text: /Películas/
    assert_select "form[role=search] input[type=hidden][name=carpeta], form[role=search] input[type=hidden][name=categoria]", count: 0
    assert_select "a[href=?]", catalog_search_path(q: "shared"), text: /Toda/
  end

  test "credit search processes candidates in bounded batches and returns every matching entry" do
    MediaItem.insert_all!(205.times.map do |index|
      title = "Batch #{index}"
      { source_key: @source.key, title: title, kind: "movie", category: "Películas",
        search_text: title.downcase, relative_path: "Películas/#{title}.mp4",
        byte_size: 1, file_modified_at: Time.current, scan_token: "search",
        catalog_metadata: { identity: ["movie", title, nil, nil, nil, nil], sources: {
          wikidata: { imdb_id: "tt1234567", credits: { director: [{ name: index < 105 ? "Other" : "Batch person" }] } }
        } } }
    end)
    filter = CatalogBrowseFilter.new(tab: "movies", query: "batch person", folder: nil, category: nil,
      order: nil, view: nil, folders: [])
    queries = []
    listener = ->(*args) { payload = args.last; queries << payload[:sql] unless payload[:cached] || payload[:name] == "SCHEMA" }
    result = ActiveSupport::Notifications.subscribed(listener, "sql.active_record") do
      CatalogSearch.new(filter, items: MediaItem.in_source(@source), collections: MediaCollection.in_source(@source)).sections
    end
    assert_equal 100, result.flat_map(&:second).size
    assert_equal 3, queries.count { |sql| sql.include?("json_each") }
    assert_operator queries.size, :<, 15, queries.inspect
  end

  test "episode credit search preloads parent decisions and excludes rejected provider data" do
    12.times do |index|
      show = collection("Parent #{index}", "series", "Series")
      episode = item("Episode #{index}", "episode", "Series", media_collection: show)
      episode.record_catalog_metadata("wikidata", { "imdb_id" => "tt1234567", "credits" => {
        "cast" => [{ "name" => "Batch performer" }] } })
      episode.record_catalog_metadata("imdb", { "match_identity" => episode.imdb_match_identity })
      if index.zero?
        episode.imdb_match_decisions.create!(imdb_id: "tt1234567", status: "rejected", media_identity: episode.imdb_match_identity)
      end
    end
    filter = CatalogBrowseFilter.new(tab: "series", query: "batch performer", folder: nil, category: nil,
      order: nil, view: nil, folders: [])
    queries = []
    listener = ->(*args) { payload = args.last; queries << payload[:sql] unless payload[:cached] || payload[:name] == "SCHEMA" }
    result = ActiveSupport::Notifications.subscribed(listener, "sql.active_record") do
      CatalogSearch.new(filter, items: MediaItem.in_source(@source), collections: MediaCollection.in_source(@source)).sections
    end
    assert_equal 11, result.flat_map(&:second).size
    assert_operator queries.count { |sql| sql.include?("imdb_match_decisions") }, :<, 6, queries.inspect
  end

  test "manual credits and presentation override search and ordering until restored" do
    @credit_film.store_manual_metadata!("credits" => { "director" => [{ "name" => "Nuevo Director" }] })
    get catalog_search_path(q: "claudia nunez")
    assert_select ".media-card[href=?]", media_item_path(@credit_film), count: 0
    assert_select ".media-card[href=?]", media_collection_path(@credit_album), count: 1
    get catalog_search_path(q: "nuevo director")
    assert_select ".media-card[href=?]", media_item_path(@credit_film), count: 1
    @credit_film.store_manual_metadata!({})
    get catalog_search_path(q: "claudia nunez")
    assert_select ".media-card[href=?]", media_item_path(@credit_film), count: 1

    @album.update!(artist: "Old Performer", search_text: "shared album old performer")
    @album.store_manual_metadata!("credits" => { "artist" => [{ "name" => "New Performer" }] })
    get catalog_search_path(q: "old performer", tipo: "music")
    assert_select ".media-card[href=?]", media_collection_path(@album), count: 0
    get catalog_search_path(q: "new performer", tipo: "music")
    assert_select ".media-card[href=?]", media_collection_path(@album), count: 1
    @album.store_manual_metadata!({})
    get catalog_search_path(q: "old performer", tipo: "music")
    assert_select ".media-card[href=?]", media_collection_path(@album), count: 1

    a = item("Shared A", "movie", "Películas", year: 2005)
    @film.update!(year: 2000)
    @film.store_manual_metadata!("title" => "A Shared film", "year" => 2025)
    a.store_manual_metadata!("title" => "Z Shared A", "year" => 1998)
    get catalog_search_path(q: "shared", tipo: "movies")
    assert_equal ["A Shared film", "Z Shared A"], css_select(".media-card .card-title").map(&:text)
    get catalog_search_path(q: "shared", tipo: "movies", orden: "year")
    assert_equal ["A Shared film", "Z Shared A"], css_select(".media-card .card-title").map(&:text)
  end

  private

  def item(title, kind, category, **attributes)
    MediaItem.create!({ source_key: @source.key, title: title, kind: kind, category: category,
      search_text: MediaText.normalize(title), relative_path: "#{category}/#{title}.mp4",
      byte_size: 1, file_modified_at: Time.current, scan_token: "search" }.merge(attributes))
  end

  def collection(title, kind, category)
    MediaCollection.create!(source_key: @source.key, title: title, kind: kind, category: category,
      relative_path: "#{category}/#{title}", search_text: MediaText.normalize(title), scan_token: "search")
  end
end
