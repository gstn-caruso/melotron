# No model/provider, no new media decoding, only existing poster bytes.
class PreparePosterPaletteJob < ApplicationJob
  queue_with_priority 20
  limits_concurrency key: ->(source_key, _reference) { source_key }, duration: 1.minute, on_conflict: :block

  def self.notify(entry)
    return unless CachedPosterPalette.enabled? && %w[movie series].include?(entry.kind)

    source_key = entry.source_key
    reference = CatalogWorkDesignInput.reference(entry)
    ActiveRecord.after_all_transactions_commit do
      perform_later(source_key, reference)
    rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError, ActiveRecord::ActiveRecordError => error
      Rails.logger.warn("Poster palette: enqueue #{error.class}")
    end
  end

  def perform(source_key, reference)
    return unless CachedPosterPalette.enabled? && MediaSource.new.key == source_key

    entry = CatalogWorkDesignInput.resolve(source_key, reference)
    return unless entry && !entry.is_a?(CatalogSaga) && %w[movie series].include?(entry.kind)

    CachedPosterPalette.new(entry).prepare
  end
end
