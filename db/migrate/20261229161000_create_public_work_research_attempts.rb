class CreatePublicWorkResearchAttempts < ActiveRecord::Migration[8.1]
  def change
    create_table :public_work_research_attempts do |t|
      t.references :public_work_research, null: false, foreign_key: true
      t.string :request_token, null: false
      t.string :state, null: false, default: "running"
      t.datetime :started_at, null: false
      t.datetime :finished_at
      t.boolean :turn_started
      t.json :tokens
      t.index :request_token, unique: true
      t.index :started_at
    end
  end
end
