class CreateLibraryRefreshRuns < ActiveRecord::Migration[8.1]
  def change
    create_table :library_refresh_runs do |t|
      t.string :source_key, null: false
      t.string :status, null: false, default: "queued"
      t.boolean :enrich, null: false, default: true
      t.json :result, null: false, default: {}
      t.string :active_job_id
      t.string :error_message
      t.timestamps
    end

    add_index :library_refresh_runs, [:source_key, :id]
    add_index :library_refresh_runs, :source_key, unique: true,
      where: "status IN ('queued', 'running')", name: "one_active_library_refresh_per_source"
  end
end
