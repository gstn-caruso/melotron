class CreateMelotron < ActiveRecord::Migration[8.1]
  def change
    create_table :media_collections do |t|
      t.string :source_key, null: false
      t.string :relative_path, null: false
      t.string :kind, null: false
      t.string :category, null: false
      t.string :title, null: false
      t.string :search_text, null: false
      t.string :artist
      t.integer :year
      t.text :description
      t.string :artwork_path
      t.string :scan_token, null: false
      t.boolean :available, default: true, null: false
      t.timestamps
      t.index [:source_key, :relative_path], unique: true
      t.index [:source_key, :available, :kind]
    end

    create_table :media_items do |t|
      t.references :media_collection, foreign_key: true
      t.string :source_key, null: false
      t.string :relative_path, null: false
      t.string :kind, null: false
      t.string :category, null: false
      t.string :title, null: false
      t.string :search_text, null: false
      t.string :original_title
      t.string :artist
      t.integer :year
      t.integer :season
      t.integer :episode
      t.integer :track
      t.text :description
      t.json :genres, default: [], null: false
      t.string :artwork_path
      t.json :subtitles, default: [], null: false
      t.bigint :byte_size, null: false
      t.datetime :file_modified_at, null: false
      t.string :scan_token, null: false
      t.boolean :available, default: true, null: false
      t.timestamps
      t.index [:source_key, :relative_path], unique: true
      t.index [:source_key, :available, :kind]
    end

    create_table :profiles do |t|
      t.string :name, null: false
      t.string :color, null: false, default: "amber"
      t.string :lastfm_name
      t.json :lastfm_artists, default: [], null: false
      t.datetime :lastfm_synced_at
      t.string :letterboxd_name
      t.json :letterboxd_feed, default: [], null: false
      t.json :letterboxd_import, default: {}, null: false
      t.datetime :letterboxd_synced_at
      t.timestamps
      t.index :name, unique: true
    end

    create_table :media_activities do |t|
      t.references :profile, null: false, foreign_key: true
      t.references :media_item, null: false, foreign_key: true
      t.float :position, default: 0, null: false
      t.float :duration, default: 0, null: false
      t.datetime :played_at
      t.boolean :completed, default: false, null: false
      t.boolean :favorite, default: false, null: false
      t.timestamps
      t.index [:profile_id, :media_item_id], unique: true
    end
  end
end
