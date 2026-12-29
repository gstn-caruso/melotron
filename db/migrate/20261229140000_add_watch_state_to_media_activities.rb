class AddWatchStateToMediaActivities < ActiveRecord::Migration[8.1]
  def change
    add_column :media_activities, :continue_dismissed, :boolean, default: false, null: false
    add_column :media_activities, :manual_watched, :boolean
    add_column :media_activities, :progress_revision, :integer, default: 0, null: false
  end
end
