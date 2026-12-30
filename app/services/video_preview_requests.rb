require "digest"
require "fileutils"

# The index supplies changed IDs; the explicit maintenance task uses the same
# candidate projection with a bounded apply limit. Neither opens media.
class VideoPreviewRequests
  BATCH_SIZE = 200
  MAX_APPLY = 20

  def self.revision(entry)
    Digest::SHA256.hexdigest([entry.source_key, entry.relative_path, *MediaFileRevision.of(entry).artifact_key].join(":"))
  end

  def self.notify(source_key, ids, source: nil)
    return if ids.empty?

    ActiveRecord.after_all_transactions_commit do
      result = import_batch(source_key, ids, source: source)
      defer_import(source_key, result.fetch(:remaining), 0)
    rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError, ActiveRecord::ActiveRecordError, SystemCallError, IOError => error
      Rails.logger.warn("Video preview: notification #{error.class}")
    end
  end

  # Persist only the exact changed IDs that could not enter the source queue.
  # A deferred import never sweeps the rest of the library.
  def self.import_batch(source_key, ids, source: nil)
    with_enqueue_lock(source_key) do
      pending = pending_revisions(source_key)
      slots = [MAX_APPLY - pending.size, 0].max
      remaining = []
      queued = 0
      failed = false
      ids.uniq.each_slice(BATCH_SIZE) do |batch|
        each_candidate(source_key, ids: batch, source: source || MediaSource.new, verify_index: source&.key == source_key) do |entry|
          request = [entry.id, revision(entry)]
          next if pending.include?(request)

          if slots.zero? || failed
            remaining << entry.id
          elsif enqueue(entry)
            pending << request
            queued += 1
            slots -= 1
          else
            remaining << entry.id
            failed = true
          end
        end
      end
      { remaining: remaining, queued: queued }
    end
  end

  def self.defer_import(source_key, ids, idle_checks)
    return if ids.empty?

    job = ContinueVideoPreviewImportJob.set(wait: 1.minute).perform_later(source_key, ids, idle_checks)
    raise ActiveJob::EnqueueError, "Video preview import continuation could not be queued" unless job
  end

  def self.report(source_key, apply: false, limit: MAX_APPLY, series_id: nil)
    raise ArgumentError, "Biblioteca inválida." unless MediaSource.new.key == source_key
    raise ArgumentError, "Límite entre 1 y #{MAX_APPLY}." unless limit.is_a?(Integer) && (1..MAX_APPLY).cover?(limit)

    if series_id
      raise ArgumentError, "Serie inválida." unless MediaCollection.in_source_key(source_key).where(kind: "series", id: series_id).exists?
    end

    action = -> do
      missing = MediaItem::VIDEO_KINDS.index_with(0)
      attempted = queued = pending_count = 0
      pending = pending_revisions(source_key)
      slots = [limit, [MAX_APPLY - pending.size, 0].max].min
      each_candidate(source_key, series_id: series_id, verify_index: true) do |entry|
        missing[entry.kind] += 1
        request = [entry.id, revision(entry)]
        if pending.include?(request)
          pending_count += 1
          next
        end
        next unless apply && attempted < slots

        attempted += 1
        if enqueue(entry)
          queued += 1
          pending << request
        end
      end
      { missing: missing, queued: queued, pending: pending_count, enqueue_failures: attempted - queued }
    end
    apply ? with_enqueue_lock(source_key, &action) : action.call
  end

  # Explicit, finite episode backfill. Cursor and upper bound are durable job
  # arguments, not a live catalogue query that grows as files arrive.
  def self.start_episode_backfill(source_key, limit: MAX_APPLY, series_id: nil)
    validate_limit!(limit)
    scope = MediaItem.in_source_key(source_key).where(kind: "episode")
    scope = scope.where(media_collection_id: series_id) if series_id
    upper = scope.maximum(:id)
    return false unless upper

    with_enqueue_lock(source_key) do
      return false if backfill_pending?(source_key)

      !!BackfillEpisodePreviewsJob.perform_later(source_key, 0, upper, limit, series_id, 0)
    end
  end

  def self.backfill_batch(source_key, cursor:, upper:, limit:, series_id: nil)
    validate_limit!(limit)
    with_enqueue_lock(source_key) do
      pending = pending_revisions(source_key)
      slots = [limit - pending.size, 0].max
      return { cursor: cursor, queued: 0, waiting: true } if slots.zero?

      queued = 0
      last_scheduled = cursor
      next_cursor = nil
      waiting = false
      each_candidate(source_key, series_id: series_id, verify_index: true, kind: "episode", after_id: cursor, upper_id: upper) do |entry|
        request = [entry.id, revision(entry)]
        next if pending.include?(request)

        unless enqueue(entry)
          next_cursor = last_scheduled
          waiting = true
          break
        end
        pending << request
        queued += 1
        last_scheduled = entry.id
        if queued >= slots
          next_cursor = last_scheduled
          break
        end
      end
      { cursor: next_cursor, queued: queued, waiting: waiting }
    end
  end

  def self.validate_limit!(limit)
    raise ArgumentError, "Límite entre 1 y #{MAX_APPLY}." unless limit.is_a?(Integer) && (1..MAX_APPLY).cover?(limit)
  end
  private_class_method :validate_limit!

  def self.backfill_pending?(source_key)
    return false unless BackfillEpisodePreviewsJob.queue_adapter_name == "solid_queue"

    unfinished(BackfillEpisodePreviewsJob).pluck(:arguments).any? do |data|
      data.is_a?(Hash) && data.fetch("arguments", []).first == source_key
    end
  end
  private_class_method :backfill_pending?

  def self.unfinished(job)
    SolidQueue::Job.where(class_name: job.name, finished_at: nil)
      .where.not(id: SolidQueue::FailedExecution.select(:job_id))
  end
  private_class_method :unfinished

  # Solid Queue persists the exact Active Job args. Keep requests pending for
  # the same source, ID and revision out of another bounded apply. The job
  # itself remains idempotent and rechecks the current file under its cache lock.
  def self.pending_revisions(source_key)
    return Set.new unless PrepareVideoPreviewJob.queue_adapter_name == "solid_queue"

    unfinished(PrepareVideoPreviewJob).pluck(:arguments).filter_map do |data|
      key, id, signature = data.is_a?(Hash) ? data["arguments"] : []
      [id, signature] if key == source_key && id.is_a?(Integer) && signature.is_a?(String)
    end.to_set
  end
  private_class_method :pending_revisions

  def self.with_enqueue_lock(source_key)
    name = Digest::SHA256.hexdigest(source_key)
    lock_path = Rails.root.join("storage", "preview-requests", "#{name}.lock")
    FileUtils.mkdir_p(lock_path.dirname)
    File.open(lock_path, "w") do |lock|
      raise IOError, "Video preview lock unavailable" unless lock.flock(File::LOCK_EX)

      yield
    end
  end
  private_class_method :with_enqueue_lock

  def self.each_candidate(source_key, ids: nil, series_id: nil, verify_index: false, kind: nil, after_id: nil, upper_id: nil, source: MediaSource.new)
    scope = MediaItem.in_source_key(source_key).where(kind: MediaItem::VIDEO_KINDS)
      .includes(:media_collection, :imdb_title_match, :imdb_match_decisions)
    scope = scope.where(id: ids) if ids
    scope = scope.where(media_collection_id: series_id) if series_id
    scope = scope.where(kind: kind) if kind
    scope = scope.where("id > ?", after_id) if after_id
    scope = scope.where("id <= ?", upper_id) if upper_id
    scope.find_in_batches(batch_size: BATCH_SIZE) do |entries|
      extra_ids = CatalogSagaMember.joins(:catalog_saga).where(media_item_id: entries.map(&:id), role: "extra",
        catalog_sagas: { source_key: source_key }).where.not(decision: "excluded").pluck(:media_item_id).to_set
      entries.each do |entry|
        extra = ExtraVideo.new(entry).extra?(recorded: extra_ids.include?(entry.id))
        yield entry if VideoPreviewArtwork.new(entry, source: source, extra: extra).request_needed?(verify_index: verify_index)
      end
    end
  end
  private_class_method :each_candidate

  def self.enqueue(entry)
    !!PrepareVideoPreviewJob.perform_later(entry.source_key, entry.id, revision(entry))
  rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError, ActiveRecord::ActiveRecordError => error
    Rails.logger.warn("Video preview: enqueue #{error.class}")
    false
  end
  private_class_method :enqueue
end
