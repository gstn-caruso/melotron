class AddConcertIdentityToFavorites < ActiveRecord::Migration[8.1]
  def change
    add_column :concert_favorites, :concert_key, :string
    add_index :concert_favorites, [:profile_id, :concert_key], unique: true
  end
end
