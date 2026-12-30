class CreateArtistResearches < ActiveRecord::Migration[8.1]
  def change
    create_table :artist_researches do |t|
      t.string :artist_id, null: false
      t.string :state, null: false, default: "idle"
      t.string :request_token
      t.datetime :attempted_at
      t.datetime :published_at
      t.json :result
      t.timestamps
      t.index :artist_id, unique: true
    end
  end
end
