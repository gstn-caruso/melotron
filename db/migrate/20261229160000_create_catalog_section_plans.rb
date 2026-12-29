class CreateCatalogSectionPlans < ActiveRecord::Migration[8.1]
  def change
    create_table :catalog_section_plans do |t|
      t.string :source_key, null: false
      t.string :surface, null: false
      t.string :locale, null: false
      t.date :period, null: false
      t.string :state, null: false, default: "idle"
      t.string :request_signature
      t.string :request_token
      t.datetime :requested_at
      t.datetime :enqueued_at
      t.datetime :started_at
      t.integer :enqueue_attempts, null: false, default: 0
      t.string :failure
      t.json :published_payload, null: false, default: {}
      t.integer :published_version, null: false, default: 1
      t.string :published_signature
      t.string :published_model
      t.datetime :generated_at
      t.timestamps
    end
    add_index :catalog_section_plans, [:source_key, :surface, :locale, :period], unique: true,
      name: "index_section_plans_on_scope_and_period"
    add_index :catalog_section_plans, [:state, :requested_at]
  end
end
