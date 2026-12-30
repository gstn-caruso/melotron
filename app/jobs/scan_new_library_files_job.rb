class ScanNewLibraryFilesJob < ApplicationJob
  queue_with_priority 20
  limits_concurrency key: "incremental-library-scan", duration: 1.hour, on_conflict: :discard

  def perform
    return unless ENV["MELOTRON_INCREMENTAL_SCAN_ENABLED"] == "1"

    source = MediaSource.new
    return unless source.configured?
    # The file lock remains authoritative even if a long NAS operation
    # outlives Solid Queue's concurrency lease.
    File.open(Rails.root.join("storage", "library-incremental-#{source.key}.lock"), "a") do |lock|
      return unless lock.flock(File::LOCK_EX | File::LOCK_NB)
      return if LibraryRefreshRun.latest(source)&.active?

      indexed = LibraryScan.new(source).call(changes: StableLibraryChanges.new(source.key))
      probed = PendingMediaProbe.new(source).call
      Rails.logger.info("Biblioteca incremental: #{indexed} incorporaciones/revisiones, #{probed} fichas técnicas preparadas")
    end
  rescue LibraryScan::Busy, MediaSource::Unavailable
    # A manual scan or inaccessible NAS is not a reason to mark anything
    # unavailable. The next periodic pass will observe the source again.
    Rails.logger.info("Biblioteca incremental: origen ocupado o no disponible")
  end
end
