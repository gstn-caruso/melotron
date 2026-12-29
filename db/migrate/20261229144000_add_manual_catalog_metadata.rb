class AddManualCatalogMetadata < ActiveRecord::Migration[8.1]
  def change
    [:media_items, :media_collections].each do |table|
      add_column table, :manual_metadata, :json, default: {}, null: false
      add_column table, :manual_search_text, :text, default: "", null: false
      add_column table, :manual_artist_key, :string
      add_index table, [:source_key, :manual_artist_key]
    end
  end
end
