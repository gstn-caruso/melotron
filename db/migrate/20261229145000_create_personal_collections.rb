class CreatePersonalCollections < ActiveRecord::Migration[8.1]
  def change
    create_table :personal_collections do |t|
      t.references :profile, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.timestamps
      t.index "profile_id, lower(name)", unique: true, name: "index_personal_collections_on_profile_and_name"
    end

    create_table :personal_collection_entries do |t|
      t.references :personal_collection, null: false, foreign_key: { on_delete: :cascade }
      t.references :media_item, foreign_key: { on_delete: :cascade }
      t.references :media_collection, foreign_key: { on_delete: :cascade }
      t.integer :position, null: false
      t.timestamps
      t.check_constraint "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "personal_collection_entries_one_title"
      t.check_constraint "position > 0", name: "personal_collection_entries_positive_position"
      t.index [:personal_collection_id, :media_item_id], unique: true, name: "personal_collection_entries_unique_item"
      t.index [:personal_collection_id, :media_collection_id], unique: true, name: "personal_collection_entries_unique_collection"
      t.index [:personal_collection_id, :position], name: "personal_collection_entries_order"
    end
  end
end
