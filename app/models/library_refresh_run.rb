class LibraryRefreshRun < ApplicationRecord
  enum :status, %w[queued running completed failed].index_with(&:itself)
  scope :active, -> { where(status: %w[queued running]) }

  def self.latest(source)
    where(source_key: source.key).order(id: :desc).first&.reconcile
  end

  def self.request!(source, enrich: true)
    latest(source)
    create!(source_key: source.key, enrich: enrich)
  rescue ActiveRecord::RecordNotUnique
    raise LibraryScan::Busy, I18n.t("messages.source_scan_busy")
  end

  def enqueue
    job = LibraryRefreshJob.new(id)
    update!(active_job_id: job.job_id)
    return if job.enqueue

    fail_with(I18n.t("messages.library_refresh_failed"))
  rescue SolidQueue::Job::EnqueueError => error
    Rails.logger.warn("Error al encolar la biblioteca: #{error.class}")
    fail_with(I18n.t("messages.library_refresh_failed"))
  rescue StandardError
    fail_with(I18n.t("messages.library_refresh_failed"))
    raise
  end

  def active?
    queued? || running?
  end

  def perform(source, refresh: LibraryRefresh.new(source))
    with_execution_lock(wait: true) do
      claimed = with_lock do
        if queued?
          running!
          true
        end
      end
      if claimed
        if source.key == source_key
          execute(refresh)
        else
          fail_with(I18n.t("messages.source_scan_interrupted"))
        end
      end
    end
    self
  rescue LibraryScan::Busy, MediaSource::Unavailable => error
    fail_with(error.message)
    self
  rescue StandardError
    fail_with(I18n.t("messages.library_refresh_failed"))
    raise
  end

  def reconcile
    return self unless running? || (queued? && updated_at < 1.minute.ago)

    # The file lock also covers synchronous Rake runs. If the process stopped
    # before recording the result, there is no legitimate running execution.
    with_execution_lock do
      with_lock do
        if running? || (queued? && updated_at < 1.minute.ago && abandoned_request?)
          fail_with(I18n.t("messages.source_scan_interrupted"))
        end
      end
    end
    self
  end

  private

  def execute(refresh)
    outcome = refresh.call(enrich: enrich)
    errors = outcome.fetch("metadata", {}).values.flat_map { |data| data.fetch("errors") }.uniq
    update!(status: errors.empty? ? :completed : :failed, result: outcome,
      error_message: errors.join("\n").presence)
  end

  def with_execution_lock(wait: false)
    path = Rails.root.join("storage", "library-refresh-#{source_key}.lock")
    File.open(path, "w") do |lock|
      yield if lock.flock(wait ? File::LOCK_EX : File::LOCK_EX | File::LOCK_NB)
    end
  end

  def abandoned_request?
    return true if active_job_id.blank?
    return false unless LibraryRefreshJob.queue_adapter.is_a?(ActiveJob::QueueAdapters::SolidQueueAdapter)

    job = SolidQueue::Job.find_by(active_job_id: active_job_id)
    job.nil? || job.failed? || job.finished?
  rescue ActiveRecord::ActiveRecordError
    false
  end

  def fail_with(message)
    update!(status: :failed, error_message: message)
  end
end
