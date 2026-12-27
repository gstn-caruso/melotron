class AddProgressStampToMediaActivities < ActiveRecord::Migration[8.1]
  def change
    add_column :media_activities, :progress_session, :string
    add_column :media_activities, :progress_sequence, :bigint
  end
end
