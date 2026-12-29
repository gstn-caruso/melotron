class CreateCatalogSagas < ActiveRecord::Migration[8.1]
  def change
    create_table :catalog_sagas do |t|
      t.string :source_key, null: false
      t.string :root_path, null: false
      t.string :title, null: false
      t.text :summary
      t.json :editorial_order, null: false, default: []
      t.string :cover_reference
      t.string :manual_title
      t.text :manual_summary
      t.string :manual_cover_reference
      t.string :input_signature
      t.string :request_token
      t.string :generation_state, null: false, default: "idle"
      t.string :generation_error
      t.datetime :requested_at
      t.datetime :enqueued_at
      t.datetime :started_at
      t.datetime :generated_at
      t.integer :enqueue_attempts, null: false, default: 0
      t.timestamps
      t.index [:source_key, :root_path], unique: true
      t.index [:generation_state, :requested_at]
    end

    create_table :catalog_saga_members do |t|
      t.references :catalog_saga, null: false, foreign_key: { on_delete: :cascade }
      t.references :media_item, foreign_key: { on_delete: :cascade }
      t.references :media_collection, foreign_key: { on_delete: :cascade }
      t.string :role, null: false
      t.string :decision, null: false, default: "auto"
      t.string :evidence, null: false
      t.timestamps
      t.check_constraint "(media_item_id IS NULL) <> (media_collection_id IS NULL)", name: "saga_member_one_entry"
      t.index [:catalog_saga_id, :media_item_id], unique: true
      t.index [:catalog_saga_id, :media_collection_id], unique: true
    end
  end
end
