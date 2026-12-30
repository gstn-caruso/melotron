class EnrichCatalogMetadataJob < ApplicationJob
  limits_concurrency key: "daily-catalog-enrichment", duration: 6.hours, on_conflict: :discard

  def perform
    return unless ENV["MELOTRON_DAILY_ENRICHMENT_ENABLED"] == "1"

    DailyCatalogEnrichment.new.call(discover_identities: ENV["MELOTRON_CATALOG_IDENTITY_DISCOVERY_ENABLED"] == "1")
  end
end
