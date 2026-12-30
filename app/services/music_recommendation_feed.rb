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
    keys = cards.map { |card| ArtistCredit.new(card.name).key }
    ids = cards.map(&:artist_id)
    owned_ids, owned_keys = Set.new, Set.new
    scopes = [MediaCollection.where(source_key: @source.key, kind: "album"), MediaItem.where(source_key: @source.key, kind: "track")]
    scopes.each do |scope|
      matches = scope.where(artist_key: keys).or(scope.where(manual_artist_key: keys))
        .or(scope.where("json_extract(catalog_metadata, '$.sources.musicbrainz.credits.artist[0].musicbrainz_id') IN (?)", ids))
      matches.find_each do |entry|
        owned_keys << ArtistCredit.new(entry.display_artist).key
        identity = MusicRecommendationSeeds.artist_for(entry)
        owned_ids << identity.first if identity
      end
    end
    cards.reject { |card| owned_ids.include?(card.artist_id) || owned_keys.include?(ArtistCredit.new(card.name).key) }
  end
end
