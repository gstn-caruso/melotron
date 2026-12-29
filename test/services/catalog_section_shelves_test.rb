require "test_helper"

class CatalogSectionShelvesTest < ActiveSupport::TestCase
  test "home exposes the same stable shelf keys and a larger opt-in candidate window" do
    source = "synthetic-design"
    18.times do |index|
      MediaItem.create!(source_key: source, kind: "movie", relative_path: "Movies/#{index}.mp4", category: "Movies", title: "Film #{index}",
        search_text: "film", scan_token: "fixture", byte_size: 1, file_modified_at: Time.current + index.seconds)
    end
    catalog = HomeCatalog.new(items: MediaItem.in_source_key(source), collections: MediaCollection.in_source_key(source), source_key: source)
    default = catalog.editorial_previews.find { |preview| preview.key.to_s == "movies" }
    expanded = CatalogSectionShelves.home(catalog: catalog).shelves.find { |shelf| shelf.key == "home:movies" }
    assert_equal 12, default.preview_entries.size
    assert_equal 18, expanded.entries.size
    assert_equal default.preview_entries, expanded.entries.first(12)
    assert_match(/\Aitem:\d+\z/, CatalogSectionShelves.reference(expanded.entries.first))
  end
end
