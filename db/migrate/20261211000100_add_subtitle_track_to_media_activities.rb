class AddSubtitleTrackToMediaActivities < ActiveRecord::Migration[8.1]
  def change
    add_column :media_activities, :subtitle_track, :string
  end
end
