class RefreshArtistResearchesJob < ApplicationJob
  limits_concurrency key: "artist-research", on_conflict: :discard

  def perform
    model = MusicResearchModel.new
    return unless model.enabled?

    source = MediaSource.new
    profile_id = ENV["MELOTRON_MUSIC_RESEARCH_PROFILE"]
    if source.configured? && profile_id.to_s.match?(/\A[1-9]\d{0,17}\z/) && (profile = Profile.find_by(id: profile_id))
      # Coordinate with the existing metadata importer (read public IDs only).
      path = Rails.root.join("storage", "catalog-metadata-#{source.key}-music.lock")
      File.open(path, "a") do |lock|
        if lock.flock(File::LOCK_EX | File::LOCK_NB)
          resolver = MusicBrainzRecommendationArtists.new(MelotronCodexSaga::MusicResearchSources::Download.new)
          MusicRecommendationSeeds.new(profile, source).resolve_missing(allowed: ArtistResearch.pilot, resolver: resolver)
        end
      end
    end

    ArtistResearch.pilot.each do |artist_id|
      ArtistResearch.refresh(artist_id, model: model)
    end
  end
end
