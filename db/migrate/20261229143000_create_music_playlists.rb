class CreateMusicPlaylists < ActiveRecord::Migration[8.1]
  def change
    create_table :music_playlists do |t|
      t.references :profile, null: false, foreign_key: { on_delete: :cascade }
      t.string :source_key, null: false
      t.string :title, null: false
      t.binary :cover_data
      t.timestamps
      t.index [:profile_id, :source_key]
    end

    create_table :music_playlist_entries do |t|
      t.references :music_playlist, null: false, foreign_key: { on_delete: :cascade }
      t.references :media_item, null: false, foreign_key: { on_delete: :cascade }
      t.integer :position, null: false
      t.index [:music_playlist_id, :position], unique: true
      t.check_constraint "position > 0", name: "music_playlist_entries_positive_position"
    end
  end
end
