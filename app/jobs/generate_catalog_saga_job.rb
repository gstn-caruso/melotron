class GenerateCatalogSagaJob < ApplicationJob
  limits_concurrency key: ->(saga_id, _token) { saga_id }, duration: 10.minutes, on_conflict: :discard

  def perform(saga_id, token)
    saga = CatalogSaga.find_by(id: saga_id, source_key: MediaSource.new.key)
    CatalogSagaEditorial.new(saga).generate(token) if saga
  end
end
