class RefreshCatalogRecommendationsJob < ApplicationJob
  limits_concurrency key: "catalog-recommendations", on_conflict: :discard

  def perform
    source = MediaSource.new
    return unless source.configured?

    now = Time.current
    played = MediaActivity.played.where(media_item_id: MediaItem.in_source(source).select(:id))
    fresh = CatalogRecommendation.where(source_key: source.key).fresh_at(now)
    profiles = Profile.where(id: played.select(:profile_id)).where.not(id: fresh.select(:profile_id))

    generator = nil
    profiles.find_each do |profile|
      generator ||= CatalogRecommendations.new(source)
      CatalogRecommendation.upsert({ profile_id: profile.id, source_key: source.key,
        selections: generator.for(profile), generated_at: now }, unique_by: [:profile_id, :source_key])
    end
  end
end
