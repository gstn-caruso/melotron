require "test_helper"

class CatalogSectionShelvesTest < ActiveSupport::TestCase
  test "canonical folder surfaces never share a plan with filtered or alternative browse scope" do
    folders = ["Películas", "Anime", "Documentales", "Música", "Recitales", "Series"]
    filter = ->(tab, folder, **options) { CatalogBrowseFilter.new(tab: tab, folder: folder, folders: folders,
      **{ query: nil, category: nil, order: nil, view: nil }.merge(options)) }
    assert_equal "movies", CatalogSectionShelves.surface_for(filter.call("movies", "Películas"), folders: folders)
    assert_nil CatalogSectionShelves.surface_for(filter.call("movies", nil), folders: folders)
    assert_nil CatalogSectionShelves.surface_for(filter.call(nil, "Anime"), folders: folders)
    assert_nil CatalogSectionShelves.scope_for("anime", folders: folders)
    assert_equal "documentaries", CatalogSectionShelves.surface_for(filter.call(nil, "Documentales"), folders: folders)
    assert_equal "music", CatalogSectionShelves.surface_for(filter.call("music", "Música"), folders: folders)
    assert_equal "concerts", CatalogSectionShelves.surface_for(filter.call("concerts", "Recitales"), folders: folders)
    assert_nil CatalogSectionShelves.surface_for(filter.call("movies", "Películas", query: "test"), folders: folders)
    assert_nil CatalogSectionShelves.surface_for(filter.call("music", "Música", view: "recent"), folders: folders)
    assert_nil CatalogSectionShelves.surface_for(filter.call("movies", "Películas", view: "all"), folders: folders)
  end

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
