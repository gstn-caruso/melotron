class CreateFilmSources < ActiveRecord::Migration[8.1]
  def change
    create_table :film_sources do |t|
      t.references :media_item, null: false, foreign_key: true
      t.string :media_identity, null: false
      t.string :provider, null: false
      t.string :origin, null: false
      t.string :url, null: false
      t.string :origin_url
      t.float :rating
      t.date :rating_date
      t.timestamps

      t.index [:media_item_id, :provider, :origin], unique: true
    end
  end
end
