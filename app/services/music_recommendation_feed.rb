# A personal recommendation combines a public research result with a local
# taste signal. Public research is reused; this join never contacts a provider.
class MusicRecommendationFeed
  Card = Data.define(:artist_id, :name, :seed_name, :reason, :evidence, :sources, :published_at)

  def initialize(profile, source)
    @profile, @source = profile, source
  end

  def cards
    seeds = MusicRecommendationSeeds.new(@profile, @source).seeds
    researches = PublicWorkResearch.where(seed_kind: "artist", seed_id: seeds.map(&:artist_id)).index_by(&:seed_id)
    candidates = seeds.flat_map do |seed|
      research = researches[seed.artist_id]
      publication = research&.publication
      next [] unless publication
      publication.fetch("recommendations").map do |candidate|
        Card.new(candidate.fetch("artist_id"), candidate.fetch("name"), seed.name, seed.reason,
          candidate.fetch("evidence"), candidate.fetch("sources"), research.published_at)
      end
    end.uniq(&:artist_id)
    exclude_owned(candidates).first(MelotronCodexSaga::MusicResearchProtocol::MAX_RECOMMENDATIONS)
  end

  private

  def exclude_owned(cards)
    return [] if cards.empty?
    cards.reject { |card| LocalMusicIdentity.artist_entries(@source.key,card.artist_id).any? }
  end
end
