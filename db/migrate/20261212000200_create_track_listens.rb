class CreateTrackListens < ActiveRecord::Migration[8.1]
  def up
    create_table :track_listens do |table|
      table.references :media_activity, null: false, foreign_key: true, index: false
      table.string :playback_id
      table.datetime :created_at, null: false
      table.index [:media_activity_id, :playback_id], unique: true
    end

    execute <<~SQL
      INSERT INTO track_listens (media_activity_id, created_at)
      SELECT media_activities.id, COALESCE(completed_at, played_at, media_activities.updated_at)
      FROM media_activities
      INNER JOIN media_items ON media_items.id = media_activities.media_item_id
      WHERE media_items.kind = 'track' AND (completed_at IS NOT NULL OR completed = TRUE)
    SQL
  end

  def down
    drop_table :track_listens
  end
end
