class CreateCollectionFavorites < ActiveRecord::Migration[8.1]
  def change
    create_table :collection_favorites do |t|
      t.references :profile, null: false, foreign_key: true, index: false
      t.references :media_collection, null: false, foreign_key: true
      t.index [:profile_id, :media_collection_id], unique: true
    end
  end
end
