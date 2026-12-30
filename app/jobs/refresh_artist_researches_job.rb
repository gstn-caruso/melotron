class RefreshArtistResearchesJob < ApplicationJob
  limits_concurrency key: "artist-research", on_conflict: :discard

  def perform
    return if CatalogEntityResearchModel.enabled?
    model = MusicResearchModel.new
    return unless model.enabled?

    MusicResearchModel.pilot.each do |artist_id|
      PublicWorkResearch.refresh(kind: "artist", seed_id: artist_id, model: model)
    end
  end
end
