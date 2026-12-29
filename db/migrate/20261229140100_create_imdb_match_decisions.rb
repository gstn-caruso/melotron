class CreateImdbMatchDecisions < ActiveRecord::Migration[8.1]
  def change
    create_table :imdb_match_decisions do |t|
      t.references :media_item, foreign_key: true
      t.references :media_collection, foreign_key: true
      t.string :media_identity, null: false
      t.string :imdb_id, null: false
      t.string :status, null: false
      t.timestamps
      t.check_constraint "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "imdb_match_decisions_one_title"
      t.check_constraint "status IN ('confirmed', 'rejected')", name: "imdb_match_decisions_status"
      t.index [:media_item_id, :media_identity, :imdb_id], unique: true, name: "imdb_match_decisions_unique_item"
      t.index [:media_collection_id, :media_identity, :imdb_id], unique: true, name: "imdb_match_decisions_unique_collection"
      t.index [:media_item_id, :media_identity], unique: true, where: "status = 'confirmed' AND media_item_id IS NOT NULL", name: "imdb_match_decisions_confirmed_item"
      t.index [:media_collection_id, :media_identity], unique: true, where: "status = 'confirmed' AND media_collection_id IS NOT NULL", name: "imdb_match_decisions_confirmed_collection"
    end
  end
end
