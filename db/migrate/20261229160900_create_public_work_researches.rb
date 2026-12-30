class CreatePublicWorkResearches < ActiveRecord::Migration[8.1]
  def change
    create_table :public_work_researches do |t|
      t.string :seed_kind, null: false
      t.string :seed_id, null: false
      t.string :state, null: false, default: "idle"
      t.string :request_token
      t.string :input_signature
      t.datetime :attempted_at
      t.datetime :published_at
      t.json :result
      t.timestamps
      t.index [:seed_kind, :seed_id], unique: true
    end
  end
end
