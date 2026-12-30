class AddPlaybackCoverageToMediaActivities < ActiveRecord::Migration[8.1]
  def change
    add_column :media_activities, :playback_coverage, :json, default: {}, null: false
  end
end
