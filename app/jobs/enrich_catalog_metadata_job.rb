class EnrichCatalogMetadataJob < ApplicationJob
  limits_concurrency key: "daily-catalog-enrichment", duration: 6.hours, on_conflict: :discard

  def perform(music_only: false, limit: nil, requests: nil, seconds: 10.minutes.to_i)
    return unless ENV["MELOTRON_DAILY_ENRICHMENT_ENABLED"] == "1"

    DailyCatalogEnrichment.new.call(music_only: music_only, limit: limit, requests: requests, seconds: seconds, discover_identities: ENV["MELOTRON_CATALOG_IDENTITY_DISCOVERY_ENABLED"] == "1",
      person_profiles: ENV["MELOTRON_PERSON_PROFILES_ENABLED"] == "1")
  end
end
