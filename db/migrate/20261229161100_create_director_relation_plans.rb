class CreateDirectorRelationPlans < ActiveRecord::Migration[8.1]
  def change
    add_column :public_work_researches, :blocking_failure, :boolean, null: false, default: false
    create_table :director_relation_plans do |t|
      t.string :source_key, null: false
      t.string :provider, null: false
      t.string :person_id, null: false
      t.string :state, null: false, default: "idle"
      t.boolean :blocking_failure, null: false, default: false
      t.string :signature
      t.string :request_token
      t.json :publication
      t.datetime :checked_at
      t.datetime :attempted_at
      t.datetime :generated_at
      t.timestamps
      t.index [:source_key, :provider, :person_id], unique: true
    end
  end
end
