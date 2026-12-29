class CreateCatalogWorkDesigns < ActiveRecord::Migration[8.1]
  def change
    create_table :catalog_work_designs do |t|
      t.string :source_key, null: false
      t.string :reference, null: false
      t.string :locale, null: false
      t.string :identity_digest, null: false
      t.string :input_signature, null: false
      t.string :request_token
      t.string :generation_state, null: false, default: "idle"
      t.string :generation_error
      t.datetime :requested_at
      t.datetime :started_at
      t.string :published_identity_digest
      t.string :published_signature
      t.json :published_payload
      t.string :published_model
      t.datetime :generated_at
      t.string :artifact_digest
      t.timestamps
      t.index [:source_key, :reference, :locale], unique: true
    end
  end
end
