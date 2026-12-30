require "test_helper"

class HomeThemeCatalogTest < ActiveSupport::TestCase
  test "projects only works, one primary theme each, excludes pinned series, abstains on stale identity" do
    source = MediaSource.new
    movie = item(source, "movie", "Películas", "Film")
    documentary = item(source, "video", "Documental", "Documentary")
    concert = item(source, "video", "Recitales", "Concert")
    audio = item(source, "track", "Música", "Track")
    talk = item(source, "video", "Charlas", "Talk")
    interview = item(source, "video", "Documental", "Interview")
    HomeTheme.exclude(interview, reason: "interview", source: "editorial_review")
    series = MediaCollection.create!(source_key: source.key, kind: "series", category: "Anime", title: "Series",
      relative_path: "Anime/Series", search_text: "series", scan_token: "test")
    chapter = item(source, "episode", "Anime", "Chapter", collection: series)
    HomeTheme.record(movie, key: "power", source: "editorial_review")
    HomeTheme.record(documentary, key: "knowledge", source: "editorial_review")
    HomeTheme.record(series, key: "identity", source: "editorial_review")
    catalog = HomeThemeCatalog.new(items: MediaItem.in_source(source), collections: MediaCollection.in_source(source))
    assert_equal %w[power identity knowledge], catalog.editorial_previews.map(&:key)
    assert_equal [movie, documentary, series].to_set, catalog.category("todo").entries.to_set
    refute_includes catalog.category("todo").entries, concert
    refute_includes catalog.category("todo").entries, audio
    refute_includes catalog.category("todo").entries, chapter
    refute_includes catalog.category("todo").entries, talk
    refute_includes catalog.category("todo").entries, interview

    pinned = [HomeThemeCatalog.reference_for(chapter)]
    filtered = HomeThemeCatalog.new(items: MediaItem.in_source(source), collections: MediaCollection.in_source(source), pinned: pinned)
    assert_equal %w[power knowledge], filtered.editorial_previews.map(&:key)
    assert_equal [series], filtered.category("identity").entries

    movie.update!(title: "Changed identity")
    assert_equal [movie], catalog.category("other").entries
    assert_empty catalog.category("power").entries
  end

  test "theme previews use bounded projection queries rather than queries per item" do
    source = MediaSource.new
    catalog = HomeThemeCatalog.new(items: MediaItem.in_source(source), collections: MediaCollection.in_source(source))
    2.times { |n| item(source, "movie", "Películas", "Fixture #{n}") }
    count_queries = lambda do
      catalog = HomeThemeCatalog.new(items: MediaItem.in_source(source), collections: MediaCollection.in_source(source))
      queries = 0
      callback = ->(*_, payload) { queries += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:cached] }
      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
        catalog.editorial_previews.flat_map(&:preview_entries).each do |entry|
          facts = HomeCardFacts.new(entry)
          facts.genre
          facts.duration
        end
      end
      queries
    end
    first = count_queries.call
    20.times { |n| item(source, "movie", "Películas", "More #{n}") }
    assert_equal first, count_queries.call
    assert_equal 12, catalog.editorial_previews.first.preview_entries.size
    assert catalog.editorial_previews.first.more_entries?
  end

  test "themed Home projects enriched Argentine membership once per request catalog instance" do
    source = MediaSource.new(location: "argentine-membership")
    25.times do |index|
      entry = item(source, "movie", "Películas", "Enriched #{index}")
      entry.record_catalog_metadata("wikidata", { "countries" => [index.even? ? "Argentina" : "Chile"] })
    end
    queries = []
    listener = ->(*_, payload) { queries << payload[:sql] unless payload[:name] == "SCHEMA" }
    catalog = HomeThemeCatalog.new(items: MediaItem.in_source(source), collections: CatalogGroup.in_source(source), source_key: source.key)
    ActiveSupport::Notifications.subscribed(listener, "sql.active_record") do
      assert catalog.present?
      catalog.saga_cards
      assert_equal 12, catalog.editorial_previews.find { |preview| preview.key == ArgentineCinema::KEY }.preview_entries.size
    end
    membership_queries = queries.select { |sql| sql.include?("json_type(manual_metadata, '$.countries')") }
    assert_equal 1, membership_queries.size
    # A fresh request still sees a new effective country, and no profile/source
    # visibility is cached outside the catalog instance.
    entry = Movie.in_source(source).find_by!(title: "Enriched 0")
    entry.store_manual_metadata!("countries" => ["Chile"])
    fresh = HomeThemeCatalog.new(items: MediaItem.in_source(source).where.not(id: Movie.in_source(source).find_by!(title: "Enriched 2").id),
      collections: CatalogGroup.in_source(source), source_key: source.key)
    assert_equal 11, fresh.category(ArgentineCinema::KEY).entries.size
  end

  test "manifest plan does not write and apply rejects duplicates or stale identity atomically" do
    source = MediaSource.new
    first = item(source, "movie", "Películas", "First")
    second = item(source, "movie", "Películas", "Second")
    row = ->(entry, key) { { "type" => entry.class.name, "id" => entry.id, "source_key" => source.key,
      "identity" => entry.catalog_identity, "key" => key } }
    rows = [row.call(first, "power"), row.call(second, "identity")]
    assert_equal({ classified: 2, excluded: 0, applied: false }, HomeThemeImport.new(source, rows).call)
    assert_empty first.reload.home_theme
    assert_raises(ArgumentError) { HomeThemeImport.new(source, rows + [rows.first]).call(apply: true) }
    assert_empty first.reload.home_theme
    second.update!(title: "Changed")
    assert_raises(ArgumentError) { HomeThemeImport.new(source, rows).call(apply: true) }
    assert_empty first.reload.home_theme
    assert_equal({ classified: 2, excluded: 0, applied: true },
      HomeThemeImport.new(source, [rows.first, row.call(second, "identity")]).call(apply: true))
    assert_equal "power", first.reload.home_theme["key"]
    assert_equal "identity", second.reload.home_theme["key"]
  end

  private

  def item(source, kind, category, title, collection: nil)
    MediaItem.create!(source_key: source.key, kind: kind, category: category, title: title,
      relative_path: "#{category}/#{title}.mp4", search_text: title, scan_token: "test", byte_size: 1, file_modified_at: Time.current, media_collection: collection)
  end
end
