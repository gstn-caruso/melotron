class CreateConcertFavorites < ActiveRecord::Migration[8.1]
  def change
    create_table :concert_favorites do |t|
      t.references :profile, null: false, foreign_key: true, index: false
      t.references :media_item, null: false, foreign_key: true
      t.index [:profile_id, :media_item_id], unique: true
    end
  end
end
