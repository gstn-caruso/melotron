class AddCatalogMetadata < ActiveRecord::Migration[8.1]
  def change
    [:media_items, :media_collections].each do |table|
      add_column table, :nfo_metadata, :json, default: {}, null: false
      add_column table, :catalog_metadata, :json, default: {}, null: false
    end
  end
end
