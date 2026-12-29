class LibraryAuditRun < ApplicationRecord
  BATCH_SIZE = 10
  enum :status, %w[queued running completed failed].index_with(&:itself)
  scope :active, -> { where(status: %w[queued running]) }

  def self.latest(source)
    where(source_key: source.key).order(id: :desc).first&.reconcile
  end

  def self.request!(source, item: nil, verify_checksum: false)
    latest(source)
    create!(source_key: source.key, requested_item_id: item&.id, verify_checksum: verify_checksum)
  rescue ActiveRecord::RecordNotUnique
    nil
  end

  def enqueue
    job = LibraryAuditJob.new(id)
    update!(active_job_id: job.job_id)
    fail_with("enqueue_failed") unless job.enqueue
  rescue StandardError => error
    Rails.logger.warn("Library audit enqueue failed: #{error.class}")
    fail_with("enqueue_failed")
  end

  def active?
    queued? || running?
  end

  def perform(source, inspection: LibraryFileInspection.new(source))
    with_execution_lock(wait: true) do
      claimed = with_lock do
        if queued?
          running!
          true
        end
      end
      if claimed
        if source.key != source_key
          fail_with("source_changed")
        else
          source.root
          inspect_batch(inspection)
          completed!
        end
      end
    end
  rescue MediaSource::Unavailable
    fail_with("source_unavailable")
  rescue StandardError
    fail_with("interrupted")
    raise
  end

  def reconcile
    return self unless running? || (queued? && updated_at < 1.minute.ago)

    with_execution_lock do
      with_lock do
        if running? || (queued? && updated_at < 1.minute.ago && abandoned_request?)
          fail_with("interrupted")
        end
      end
    end
    self
  end

  private

  def inspect_batch(inspection)
    entries = MediaItem.where(source_key: source_key)
    targets = if requested_item_id
      entries.where(id: requested_item_id).to_a
    else
      entries.where(available: true).left_joins(:library_audit_observation).order(Arel.sql(<<~SQL)).limit(BATCH_SIZE).to_a
        CASE WHEN library_audit_observations.checked_at IS NULL
          OR library_audit_observations.byte_size != media_items.byte_size
          OR library_audit_observations.file_modified_at != media_items.file_modified_at THEN 0 ELSE 1 END,
        library_audit_observations.checked_at ASC, media_items.id ASC
      SQL
    end
    targets.each do |item|
      revision = MediaFileRevision.of(item)
      result = inspection.call(item, revision: revision, verify_checksum: requested_item_id.present? && verify_checksum?)
      if LibraryAuditObservation.record_check(item, revision: revision, status: result.status, checksum: result.checksum)
        increment!(:checked_count)
      end
    end
  end

  def with_execution_lock(wait: false)
    path = Rails.root.join("storage", "library-audit-#{source_key}.lock")
    File.open(path, "w") do |lock|
      yield if lock.flock(wait ? File::LOCK_EX : File::LOCK_EX | File::LOCK_NB)
    end
  end

  def abandoned_request?
    return true if active_job_id.blank?
    return false unless LibraryAuditJob.queue_adapter.is_a?(ActiveJob::QueueAdapters::SolidQueueAdapter)

    job = SolidQueue::Job.find_by(active_job_id: active_job_id)
    job.nil? || job.failed? || job.finished?
  rescue ActiveRecord::ActiveRecordError
    false
  end

  def fail_with(code)
    update!(status: :failed, error_code: code)
  end
end
