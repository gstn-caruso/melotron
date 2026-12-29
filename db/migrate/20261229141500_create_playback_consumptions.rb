class CreatePlaybackConsumptions < ActiveRecord::Migration[8.1]
  def change
    create_table :playback_consumptions do |t|
      t.references :media_activity, null: false, foreign_key: true, index: false
      t.string :playback_id, null: false
      t.date :month, null: false
      t.bigint :milliseconds, null: false
      t.timestamps
      t.index [:media_activity_id, :playback_id, :month], unique: true, name: "idx_playback_consumptions_identity"
    end
  end
end
