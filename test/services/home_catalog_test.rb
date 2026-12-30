require "test_helper"

class HomeCatalogTest < ActiveSupport::TestCase
  test "editorial previews load only visible records even when classifications overlap in a large library" do
    source = MediaSource.new(location: "preview-volume")
    items = MediaItem.in_source(source)
    collections = MediaCollection.in_source(source)
    timestamps = Time.utc(2026, 12, 21)
    rows = 240.times.map do |index|
      title = format("Movie %03d", index + 1)
      { source_key: source.key, title: title, kind: "movie", category: "Películas",
        relative_path: "Películas/#{title}.mp4", search_text: title.downcase, scan_token: "test",
        genres: ["Drama", "Action"], year: 1998, byte_size: 1, file_modified_at: timestamps - index.days }
    end
    MediaItem.insert_all!(rows)
    catalog = HomeCatalog.new(items: items, collections: collections)

    instantiated = 0
    counter = lambda do |*args|
      payload = args.last
      instantiated += payload.fetch(:record_count) if payload[:class_name] == "MediaItem"
    end
    previews = ActiveSupport::Notifications.subscribed(counter, "instantiation.active_record") { catalog.editorial_previews }

    expected = (1..12).map { |index| format("Movie %03d", index) }
    assert_equal 12, instantiated
    assert_equal [:action_adventure, :drama, 1990], previews.map(&:key)
    previews.each do |shelf|
      assert_equal expected, shelf.preview_entries.map(&:title)
      assert shelf.more_entries?
    end
    assert_equal 240, catalog.category(HomeCatalog.folder_key("Películas")).entries.size
    assert_equal 240, catalog.category("drama").entries.size
    assert_equal (1..240).map { |index| format("Movie %03d", index) }, catalog.category("1990").entries.map(&:title)
  end

  test "special Argentine shelf sorts all candidates before applying preview limit and cannot be reordered by section plans" do
    source = MediaSource.new(location: "argentine-fixture")
    items = MediaItem.in_source(source)
    15.times do |index|
      entry = items.create!(title: format("Argentine %02d", index), relative_path: "Cine Argentino/#{index}.mp4",
        kind: "movie", category: "Cine Argentino", search_text: "argentine #{index}", year: 1998, byte_size: 1,
        file_modified_at: Time.current - index.days, scan_token: "test", genres: ["Drama"])
      entry.update!(imdb_rating: 5 + index.fdiv(10)) unless index.zero?
    end
    normal = items.create!(title: "Other film", relative_path: "Películas/other.mp4", kind: "movie",
      category: "Películas", search_text: "other", year: 1998, byte_size: 1, file_modified_at: Time.current,
      scan_token: "test", genres: ["Drama"])
    catalog = HomeCatalog.new(items: items, collections: CatalogGroup.in_source(source))
    previews = catalog.editorial_previews
    shelf = previews.find { |section| section.key.to_s == ArgentineCinema::KEY }
    assert_equal (3..14).to_a.reverse.map { |i| format("Argentine %02d", i) }, shelf.preview_entries.map(&:title)
    assert shelf.more_entries?
    assert_equal (0..14).to_a.reverse.map { |i| format("Argentine %02d", i) }, catalog.category(ArgentineCinema::KEY).entries.map(&:title)
    assert_equal [normal], previews.find { |section| section.key == :drama }.preview_entries
    assert_equal 16, catalog.category("drama").entries.size
    refute_includes CatalogSectionShelves.home(catalog: catalog, previews: previews).shelves.map(&:key), "home:argentine_cinema"
  end

  test "exactly twelve entries do not suggest extra editorial entries" do
    source = MediaSource.new(location: "preview-boundary")
    items = MediaItem.in_source(source)
    12.times do |index|
      items.create!(title: "Movie #{index}", relative_path: "#{index}.mp4", kind: "movie", category: "Películas",
        search_text: "movie #{index}", year: 1998, byte_size: 1, file_modified_at: Time.current, scan_token: "test")
    end
    catalog = HomeCatalog.new(items: items, collections: MediaCollection.in_source(source))

    assert_equal 12, catalog.editorial_previews.sole.preview_entries.size
    assert_not catalog.editorial_previews.sole.more_entries?
  end
  test "effective classifications preload identity in batches independently of shelf size" do
    source = MediaSource.new(location: "editorial-classification-volume")
    items = MediaItem.in_source(source)
    collections = MediaCollection.in_source(source)
    timestamps = Time.utc(2026, 12, 21)
    create_entry = lambda do |index|
      entry = items.create!(title: "Movie #{index}", relative_path: "Películas/#{index}.mp4", kind: "movie", category: "Películas",
        search_text: "movie #{index}", imdb_id: format("tt%07d", index), byte_size: 1,
        file_modified_at: timestamps - index.days, scan_token: "test")
      entry.record_catalog_metadata("cinemeta", { "genres" => ["Drama"], "imdb_id" => entry.imdb_id })
      entry
    end

    2.times { |index| create_entry.call(index + 1) }
    query_count = lambda do
      count = 0
      listener = lambda do |*args|
        payload = args.last
        count += 1 unless payload[:cached] || payload[:name].in?(%w[SCHEMA TRANSACTION])
      end
      previews = ActiveSupport::Notifications.subscribed(listener, "sql.active_record") do
        HomeCatalog.new(items: items, collections: collections).editorial_previews.tap do |shelves|
          shelves.flat_map(&:preview_entries).each(&:catalog_genres)
        end
      end
      [count, previews.sole]
    end

    small_count, shelf = query_count.call
    assert_equal :drama, shelf.key
    assert_equal 2, shelf.preview_entries.size
    18.times { |index| create_entry.call(index + 3) }
    large_count, shelf = query_count.call
    assert_equal 12, shelf.preview_entries.size
    assert shelf.more_entries?
    assert_equal small_count, large_count, "Queries grew from #{small_count} to #{large_count}"

    stale = items.find_by!(title: "Movie 1")
    stale.update!(title: "Corrected identity")
    rejected = items.find_by!(title: "Movie 2")
    rejected.record_catalog_metadata("cinemeta", { "genres" => ["Drama"], "imdb_id" => "tt9999999" })
    assert_equal 18, HomeCatalog.new(items: items, collections: collections).category("drama").entries.size
    assert_equal ["Corrected identity", "Movie 2"], HomeCatalog.new(items: items, collections: collections).category("movies").entries.map(&:title)
  end

end
