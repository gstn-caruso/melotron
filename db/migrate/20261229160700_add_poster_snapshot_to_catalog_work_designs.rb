class AddPosterSnapshotToCatalogWorkDesigns < ActiveRecord::Migration[8.1]
  def change
    add_column :catalog_work_designs, :poster_snapshot, :json
  end
end
