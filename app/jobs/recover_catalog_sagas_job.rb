class RecoverCatalogSagasJob < ApplicationJob
  def perform
    source = MediaSource.new
    return unless source.configured?

    sagas = CatalogSaga.in_source_key(source.key)
    sagas.where(generation_state: "pending", requested_at: ..CatalogSaga::RECOVERY_INTERVAL.ago).find_each do |saga|
      saga.enqueue_generation(saga.request_token)
    end
    sagas.where(generation_state: "running", started_at: ..CatalogSaga::RECOVERY_INTERVAL.ago).find_each do |saga|
      saga.with_lock do
        if saga.generation_state == "running" && saga.started_at < CatalogSaga::RECOVERY_INTERVAL.ago
          saga.update!(generation_state: "failed", generation_error: "interrupted")
        end
      end
    end
  end
end
