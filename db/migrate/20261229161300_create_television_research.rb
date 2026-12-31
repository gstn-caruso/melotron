class CreateTelevisionResearch < ActiveRecord::Migration[8.1]
  def up
    create_table :television_research_attempts do |t|
      t.string :country, null: false
      t.string :state, null: false
      t.datetime :started_at, null: false
      t.datetime :finished_at
      t.string :cursor_start
      t.string :cursor_next
      t.string :observation_digest
      t.json :observed_identities
      t.boolean :blocking_failure, null: false, default: false
      t.boolean :turn_started
      t.json :tokens
      t.timestamps
      t.index [:country, :started_at]
      t.index [:country, :cursor_start, :state, :id], name: "index_tv_attempt_page_observation"
      t.index :started_at
    end
    create_table :television_channel_candidates do |t|
      t.string :country, null: false
      t.string :qid, null: false
      t.string :name, null: false
      t.string :official_url, null: false
      t.string :provider, null: false
      t.string :provider_id, null: false
      t.string :source_url, null: false
      t.string :state, null: false, default: "pending"
      t.timestamps
      t.index [:country, :provider, :provider_id], unique: true, name: "index_tv_candidates_identity"
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Television research contains durable review decisions and attempt receipts"
  end
end
