require "test_helper"

class CatalogEntryTest < ActiveSupport::TestCase
  Source = Data.define(:key)

  test "both catalog entry types scope availability and normalized search to their source" do
    [MediaItem, MediaCollection].each do |model|
      matching = create_entry(model, "one", "Café 100%", source_key: "primary")
      create_entry(model, "two", "Café 100%", source_key: "secondary")
      create_entry(model, "three", "Café 100%", source_key: "primary", available: false)
      create_entry(model, "four", "Casa 100", source_key: "primary")

      assert_equal [matching], model.in_source(Source.new("primary")).matching("CAFÉ 100%").to_a
    end
  end

  test "representative is first available member in playback order" do
    collection = create_entry(MediaCollection, "collection", "Collection", source_key: "primary")
    late = create_entry(MediaItem, "late", "Second", source_key: "primary", media_collection: collection, episode: 2)
    first = create_entry(MediaItem, "first", "First", source_key: "primary", media_collection: collection, episode: 1)
    create_entry(MediaItem, "unavailable", "Unavailable", source_key: "primary", media_collection: collection, episode: 0, available: false)

    create_entry(MediaItem, "foreign", "Foreign", source_key: "secondary", media_collection: collection, episode: 0)

    assert_equal first, collection.representative
    assert_equal [first.id, late.id], collection.available_items.ids
    assert_equal collection.available_items.ids, first.collection_members.ids
    assert_empty create_entry(MediaItem, "standalone", "Standalone", source_key: "primary").collection_members
  end

  private

  def create_entry(model, path, title, **attributes)
    fields = { relative_path: path, title: title, search_text: MediaText.normalize(title),
      category: "Synthetic", scan_token: "test", kind: model == MediaItem ? "episode" : "series" }
    fields.merge!(byte_size: 1, file_modified_at: Time.current) if model == MediaItem
    model.create!(fields.merge(attributes))
  end
end
