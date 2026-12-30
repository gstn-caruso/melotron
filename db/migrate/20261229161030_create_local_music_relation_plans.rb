class CreateLocalMusicRelationPlans < ActiveRecord::Migration[8.1]
  def change
    create_table :local_music_relation_plans do |t|
      t.string :source_key, null:false
      t.string :reference, null:false
      t.string :state, null:false, default:"idle"
      t.boolean :dirty, null:false, default:false
      t.string :request_token
      t.string :signature
      t.string :seed_signature
      t.json :publication
      t.datetime :generated_at
      t.datetime :enqueued_at
      t.integer :enqueue_attempts, null:false, default:0
      t.timestamps
      t.index [:source_key,:reference], unique:true
    end
  end
end
