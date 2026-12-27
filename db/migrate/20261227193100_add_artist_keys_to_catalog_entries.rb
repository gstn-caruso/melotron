class AddArtistKeysToCatalogEntries < ActiveRecord::Migration[8.1]
  class IndexedItem < ActiveRecord::Base
    self.table_name = "media_items"
  end

  class IndexedCollection < ActiveRecord::Base
    self.table_name = "media_collections"
  end

  def up
    [IndexedItem, IndexedCollection].each do |model|
      table = model.table_name
      add_column table, :artist_key, :string
      model.reset_column_information
      model.where.not(artist: nil).select(:id, :artist).find_each do |entry|
        # Keep the historical backfill independent of future application models.
        key = entry.artist.to_s.squish.presence&.downcase(:fold)&.unicode_normalize
        entry.update_columns(artist_key: key)
      end
      add_index table, [:source_key, :artist_key]
    end
  end

  def down
    [IndexedItem, IndexedCollection].each do |model|
      table = model.table_name
      remove_index table, [:source_key, :artist_key]
      remove_column table, :artist_key
    end
  end
end
