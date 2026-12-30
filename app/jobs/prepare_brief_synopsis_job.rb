# Source-scoped exact work references, no external lookup or model bill.
class PrepareBriefSynopsisJob < ApplicationJob
  queue_with_priority 20
  limits_concurrency key: ->(source_key, _reference) { source_key }, duration: 1.minute, on_conflict: :block

  def self.notify(entry)
    return unless BriefSynopsis.enabled? && entry.available? && %w[movie series episode video album].include?(entry.kind)

    return unless BriefSynopsis.new(entry).needs_prepare?

    reference = CatalogWorkDesignInput.reference(entry)
    ActiveRecord.after_all_transactions_commit do
      perform_later(entry.source_key, reference)
    rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError, ActiveRecord::ActiveRecordError => error
      Rails.logger.warn("Brief synopsis: enqueue #{error.class}")
    end
  end

  def self.notify_scope(scope, source_key)
    return unless BriefSynopsis.enabled?

    references = []
    scope.with_catalog_metadata_identities.find_each(batch_size: 100) do |entry|
      references << CatalogWorkDesignInput.reference(entry) if BriefSynopsis.new(entry).needs_prepare?
    end
    references.each_slice(50) do |batch|
      perform_later(source_key, batch)
    rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError, ActiveRecord::ActiveRecordError => error
      Rails.logger.warn("Brief synopsis batch: enqueue #{error.class}")
    end
  end

  def perform(source_key, reference)
    return unless BriefSynopsis.enabled? && MediaSource.new.key == source_key

    references = reference.is_a?(Array) ? reference : [reference]
    return unless references.size.between?(1, 50) && references.uniq.size == references.size

    references.each { |ref| prepare(source_key, ref) }
  end

  private

  def prepare(source_key, reference)
    match = CatalogWorkDesignInput::REFERENCE.match(reference.to_s)
    return unless match && %w[item collection].include?(match[1])

    model = CatalogWorkDesignInput::MODELS.fetch(match[1])
    entry = model.in_source_key(source_key).find_by(id: match[2])
    BriefSynopsis.new(entry).prepare if entry && %w[movie series episode video album].include?(entry.kind)
  end
end
