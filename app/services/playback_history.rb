# Consumption rows are cumulative observations split by UTC month. A playback
# is their profile/activity/session identity, not each heartbeat or month.
class PlaybackHistory
  Event = Data.define(:activity, :started_at, :ended_at, :measured_ms) do
    def legacy? = measured_ms.nil?
  end

  def initialize(profile)
    @profile = profile
  end

  def events
    rows = MediaActivity.connection.select_all(MediaActivity.sanitize_sql_array([<<~SQL, @profile.id, @profile.id])).to_a
      WITH events AS (
        SELECT a.id AS activity_id, p.playback_id, MIN(p.created_at) AS started_at,
          MAX(p.updated_at) AS ended_at, SUM(p.milliseconds) AS measured_ms
        FROM media_activities a JOIN playback_consumptions p ON p.media_activity_id = a.id
        WHERE a.profile_id = ? AND p.milliseconds > 0
        GROUP BY a.id, p.playback_id
        UNION ALL
        SELECT a.id, NULL, a.played_at, a.played_at, NULL
        FROM media_activities a
        WHERE a.profile_id = ? AND a.played_at IS NOT NULL AND NOT EXISTS
          (SELECT 1 FROM playback_consumptions p WHERE p.media_activity_id = a.id AND p.milliseconds > 0)
      )
      SELECT * FROM events ORDER BY started_at DESC, activity_id DESC, playback_id DESC
    SQL
    activities = @profile.media_activities.where(id: rows.map { |row| row.fetch("activity_id") })
      .includes(media_item: :media_collection).index_by(&:id)
    rows.filter_map do |row|
      activity = activities[row.fetch("activity_id")]
      Event.new(activity, utc_time(row.fetch("started_at")), utc_time(row.fetch("ended_at")), row["measured_ms"]) if activity
    end
  end

  private

  def utc_time(value)
    ActiveRecord::Type::DateTime.new.deserialize(value)
  end
end
