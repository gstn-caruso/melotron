class CreateCatalogRecommendations < ActiveRecord::Migration[8.1]
  def change
    create_table :catalog_recommendations do |t|
      t.references :profile, null: false, foreign_key: true, index: false
      t.string :source_key, null: false
      t.json :selections, null: false, default: {}
      t.datetime :generated_at, null: false
      t.index [:profile_id, :source_key], unique: true
    end
  end
end
