# No recurring job or startup backfill. This finite chain starts only through
# the explicit maintenance task; at most 20 source previews pending at once.
class BackfillEpisodePreviewsJob < ApplicationJob
  queue_with_priority 20
  MAX_IDLE_CHECKS = 30
  limits_concurrency key: ->(source_key, *) { source_key }, duration: 2.minutes, on_conflict: :block

  def perform(source_key, cursor, upper, limit, series_id, idle_checks)
    source = MediaSource.new
    return unless source.key == source_key
    return unless [cursor, upper, idle_checks].all? { |v| v.is_a?(Integer) && v >= 0 } && cursor <= upper
    return unless idle_checks < MAX_IDLE_CHECKS

    result = VideoPreviewRequests.backfill_batch(source_key, cursor: cursor, upper: upper, limit: limit, series_id: series_id)
    if result.fetch(:waiting)
      if idle_checks + 1 < MAX_IDLE_CHECKS
        continuation = self.class.set(wait: 1.minute).perform_later(source_key, result.fetch(:cursor), upper, limit, series_id, idle_checks + 1)
        raise ActiveJob::EnqueueError, "Episode preview backfill could not schedule continuation" unless continuation
      else
        raise ActiveJob::EnqueueError, "Episode preview backfill paused: pending queue or enqueue failure"
      end
    elsif (next_cursor = result.fetch(:cursor))
      continuation = self.class.set(wait: 30.seconds).perform_later(source_key, next_cursor, upper, limit, series_id, 0)
      raise ActiveJob::EnqueueError, "Episode preview backfill could not schedule continuation" unless continuation
    else
      Rails.logger.info("Episode preview backfill finished scheduling the finite catalogue range")
    end
  end
end
