# The import notification admits at most 20 preview decodes per source. Any
# overflow is a durable, exact-ID continuation, not a whole-library scan.
class ContinueVideoPreviewImportJob < ApplicationJob
  queue_with_priority 20
  MAX_IDLE_CHECKS = 30
  limits_concurrency key: ->(source_key, *) { source_key }, duration: 2.minutes, on_conflict: :block

  def perform(source_key, ids, idle_checks)
    source = MediaSource.new
    return unless source.key == source_key
    return unless ids.is_a?(Array) && ids.all? { |id| id.is_a?(Integer) && id.positive? }
    return unless idle_checks.is_a?(Integer) && idle_checks >= 0

    result = VideoPreviewRequests.import_batch(source_key, ids, source: source)
    remaining = result.fetch(:remaining)
    return if remaining.empty?

    idle = result.fetch(:queued).positive? ? 0 : idle_checks + 1
    raise ActiveJob::EnqueueError, "Video preview import paused: queue did not drain" if idle >= MAX_IDLE_CHECKS

    VideoPreviewRequests.defer_import(source_key, remaining, idle)
  end
end
