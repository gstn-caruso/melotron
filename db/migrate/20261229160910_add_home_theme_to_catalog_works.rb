class AddHomeThemeToCatalogWorks < ActiveRecord::Migration[8.1]
  def change
    add_column :media_items, :home_theme, :json, default: {}, null: false
    add_column :media_collections, :home_theme, :json, default: {}, null: false
  end
end
