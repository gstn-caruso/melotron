class CreateLibraryAudit < ActiveRecord::Migration[8.1]
  def change
    create_table :library_audit_observations do |t|
      t.references :media_item, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.bigint :byte_size, null: false
      t.datetime :file_modified_at, null: false
      t.string :status
      t.datetime :checked_at
      t.string :sha256
      t.datetime :checksum_checked_at
      t.datetime :playback_failed_at
      t.timestamps
    end

    create_table :library_audit_runs do |t|
      t.string :source_key, null: false
      t.string :status, null: false, default: "queued"
      t.bigint :requested_item_id
      t.boolean :verify_checksum, null: false, default: false
      t.integer :checked_count, null: false, default: 0
      t.string :error_code
      t.string :active_job_id
      t.timestamps
    end
    add_index :library_audit_runs, [:source_key, :id]
    add_index :library_audit_runs, :source_key, unique: true,
      where: "status IN ('queued', 'running')", name: "one_active_library_audit_per_source"
  end
end
