# Solid Queue is a different process and database. Read only aggregate counts
# and bounded recent timestamps (not job arguments/errors/IDs) on the admin page.
class PerformanceQueueSnapshot
  LIMIT = 1000
  STATES = { ready: "ReadyExecution", claimed: "ClaimedExecution", scheduled: "ScheduledExecution", blocked: "BlockedExecution", failed: "FailedExecution" }.freeze

  def self.read(now: Time.current)
    return unless ActiveJob::Base.queue_adapter.class.name == "ActiveJob::QueueAdapters::SolidQueueAdapter"

    states = STATES.transform_values { |name| SolidQueue.const_get(name).count }
    oldest = SolidQueue::ReadyExecution.minimum(:created_at)
    claimed = SolidQueue::ClaimedExecution.minimum(:created_at)
    recent = SolidQueue::Job.where(finished_at: (now - 1.hour)..now)
    elapsed = recent.order(finished_at: :desc).limit(LIMIT).pluck(:created_at, :scheduled_at, :finished_at).filter_map do |created, scheduled, finished|
      started = [created, scheduled].compact.max
      seconds = finished - started if started && finished
      seconds if seconds && seconds >= 0
    end.sort
    { states: states, oldest_ready_seconds: ([now - oldest, 0].max if oldest), oldest_claimed_seconds: ([now - claimed, 0].max if claimed),
      finished_count: recent.count, elapsed_sample_count: elapsed.size, elapsed_p50: quantile(elapsed, 0.5), elapsed_p95: quantile(elapsed, 0.95) }
  rescue ActiveRecord::ActiveRecordError, NameError
    nil
  end

  def self.quantile(values, percentile)
    values[(values.size * percentile).ceil - 1] unless values.empty?
  end
  private_class_method :quantile
end
