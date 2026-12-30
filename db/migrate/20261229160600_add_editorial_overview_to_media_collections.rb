class AddEditorialOverviewToMediaCollections < ActiveRecord::Migration[8.1]
  def change
    add_column :media_collections, :editorial_overview, :json
  end
end
