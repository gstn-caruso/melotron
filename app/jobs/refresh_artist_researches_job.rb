class RefreshArtistResearchesJob < ApplicationJob
  limits_concurrency key: "artist-research", on_conflict: :discard

  def perform
    model = MusicResearchModel.new
    return unless model.enabled?

    ArtistResearch.pilot.each do |artist_id|
      ArtistResearch.refresh(artist_id, model: model)
    end
  end
end
