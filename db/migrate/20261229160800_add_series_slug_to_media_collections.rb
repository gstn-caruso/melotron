class AddSeriesSlugToMediaCollections < ActiveRecord::Migration[8.1]
  class IndexedCollection < ActiveRecord::Base
    self.table_name = "media_collections"
  end

  def up
    add_column :media_collections, :series_slug, :string
    add_index :media_collections, [:source_key, :series_slug], unique: true
    IndexedCollection.reset_column_information
    SeriesSlug.assign_missing!(IndexedCollection.all)
  end

  def down
    remove_index :media_collections, [:source_key, :series_slug]
    remove_column :media_collections, :series_slug
  end
end
