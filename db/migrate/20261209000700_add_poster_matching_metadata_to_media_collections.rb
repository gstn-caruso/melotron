class AddPosterMatchingMetadataToMediaCollections < ActiveRecord::Migration[8.1]
  def change
    add_column :media_collections, :original_title, :string
    add_column :media_collections, :imdb_id, :string
  end
end
