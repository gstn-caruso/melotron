class ResearchCatalogEntityJob < ApplicationJob
  queue_as :catalog_research
  limits_concurrency key: "catalog-entity-research", duration: 10.minutes, on_conflict: :discard

  # An explicitly isolated admin pilot can exercise exactly one existing tick.
  # Recurrence uses a bounded heartbeat loop with no per-second queue records.
  def perform(once: false)
    return unless CatalogEntityResearchModel.enabled?
    schedule = CatalogResearchSchedule.new(source: MediaSource.new)
    once ? schedule.tick : CatalogResearchPulse.new(schedule: schedule).call
  end
end
