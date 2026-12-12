class AddCommunityFeedbackAndSeriesScores < ActiveRecord::Migration[8.1]
  def change
    create_table :media_comments do |table|
      table.references :profile, null: false, foreign_key: true
      table.references :media_item, foreign_key: true
      table.references :media_collection, foreign_key: true
      table.text :body, null: false
      table.boolean :spoilers, null: false, default: false
      table.timestamps
      table.check_constraint "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "media_comments_one_title"
    end

    create_table :media_ratings do |table|
      table.references :profile, null: false, foreign_key: true
      table.references :media_item, foreign_key: true, index: false
      table.references :media_collection, foreign_key: true, index: false
      table.float :rating, null: false
      table.timestamps
      table.index [:media_item_id, :profile_id], unique: true
      table.index [:media_collection_id, :profile_id], unique: true
      table.check_constraint "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "media_ratings_one_title"
    end

    add_column :media_collections, :imdb_rating, :float
    change_column_null :imdb_title_matches, :media_item_id, true
    add_reference :imdb_title_matches, :media_collection, foreign_key: true, index: { unique: true }
    add_check_constraint :imdb_title_matches, "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "imdb_title_matches_one_title"

    change_column_null :film_sources, :media_item_id, true
    add_reference :film_sources, :media_collection, foreign_key: true
    add_index :film_sources, [:media_collection_id, :provider, :origin], unique: true
    add_check_constraint :film_sources, "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "film_sources_one_title"
  end
end
