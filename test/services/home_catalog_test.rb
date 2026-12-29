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
end
