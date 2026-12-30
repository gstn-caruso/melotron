class AddBriefSynopsesToCatalogWorks < ActiveRecord::Migration[8.1]
  def change
    add_column :media_items, :brief_synopses, :json, default: {}, null: false
    add_column :media_collections, :brief_synopses, :json, default: {}, null: false
  end
end
