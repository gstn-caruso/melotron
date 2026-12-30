# Extra opt-in gates automatic scheduling. Merely enabling the existing
# manual cover pilot does not start automatic background requests.
class CatalogBackgroundRequests
  def self.enabled?(entry, model: CatalogWorkDesignModel.new, pilot: CatalogWorkDesign.pilot,
    enabled: ENV["MELOTRON_CATALOG_BACKGROUND_ENABLED"] == "1")
    return false unless enabled && model.enabled? && entry && pilot.size <= CatalogWorkDesign::MAX_PILOT &&
      pilot.include?(CatalogWorkDesignInput.reference(entry))
    (entry.is_a?(MediaItem) && entry.kind == "movie" && entry.available?) ||
      (entry.is_a?(CatalogSaga) && entry.qualified?)
  end

  def self.notify(entry)
    return unless enabled_globally?

    reference = CatalogWorkDesignInput.reference(entry)
    candidates(entry.source_key).each do |work|
      matching = CatalogWorkDesignInput.reference(work) == reference ||
        (work.is_a?(CatalogSaga) && work.visible_members.any? { |member| member.reference == reference })
      enqueue(work) if matching
    end
  end

  # Inspect only the explicit pilot after an import. The sampler reuses an
  # identical snapshot, and the design request deduplicates exact signatures.
  def self.notify_source(source_key)
    return unless enabled_globally?

    candidates(source_key).each { |work| enqueue(work) }
  end

  def self.enabled_globally?
    ENV["MELOTRON_CATALOG_BACKGROUND_ENABLED"] == "1" && CatalogWorkDesignModel.new.enabled?
  end
  private_class_method :enabled_globally?

  def self.candidates(source_key)
    CatalogWorkDesign.pilot.filter_map do |reference|
      entry = CatalogWorkDesignInput.resolve(source_key, reference)
      entry if enabled?(entry)
    end
  end
  private_class_method :candidates

  def self.enqueue(entry)
    ActiveRecord.after_all_transactions_commit do
      begin
        PrepareCatalogBackgroundJob.perform_later(entry.source_key, CatalogWorkDesignInput.reference(entry))
      rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError, ActiveRecord::ActiveRecordError => error
        Rails.logger.warn("Catalog background: enqueue #{error.class}")
      end
    end
  end
  private_class_method :enqueue
end
