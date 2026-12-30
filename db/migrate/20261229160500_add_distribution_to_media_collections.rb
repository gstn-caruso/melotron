class AddDistributionToMediaCollections < ActiveRecord::Migration[8.1]
  def change
    add_column :media_collections, :distribution, :string
    add_column :media_collections, :distribution_source_url, :string
  end
end
