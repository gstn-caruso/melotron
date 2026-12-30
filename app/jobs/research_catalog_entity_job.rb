class ResearchCatalogEntityJob < ApplicationJob
  limits_concurrency key: "catalog-entity-research", duration: 10.minutes, on_conflict: :discard

  def perform
    return unless CatalogEntityResearchModel.enabled?
    CatalogResearchSchedule.new(source: MediaSource.new).tick
  end
end
