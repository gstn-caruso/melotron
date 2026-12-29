class AddMetadataIdentityToCatalogSagas < ActiveRecord::Migration[8.1]
  def change
    add_column :catalog_sagas, :metadata_identity, :string
    add_index :catalog_sagas, [:source_key, :metadata_identity], unique: true
  end
end
