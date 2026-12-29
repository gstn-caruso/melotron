class DiscoverCatalogSagaRelationshipsJob < ApplicationJob
  PAGE_SIZE = 50
  limits_concurrency key: ->(source_key, _cursor = nil) { source_key }, duration: 10.minutes, on_conflict: :block

  def perform(source_key, cursor = nil)
    source = MediaSource.new
    return unless source.configured? && source.key == source_key

    continuation = CatalogSagaRelationshipDiscovery.new(source_key).scan(limit: PAGE_SIZE, after: cursor, schedule_editorial: false)
    self.class.perform_later(source_key, continuation) if continuation
  end
end
