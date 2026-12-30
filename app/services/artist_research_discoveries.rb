# The artist page uses the same public artist dossier as personalized music
# discovery, without needing private listening history to look it up.
class ArtistResearchDiscoveries
  Card = Data.define(:candidate, :local_name)
  attr_reader :local, :external, :seed_name

  def initialize(artist, source)
    @local, @external = [], []
    seeds = (artist.albums + artist.available_tracks).filter_map { |entry| MusicRecommendationSeeds.artist_for(entry) }.uniq
    return unless seeds.map(&:first).uniq.one?
    research = PublicWorkResearch.find_by(seed_kind: "artist", seed_id: seeds.first.first)
    result = research&.publication
    return unless result
    @seed_name = result.fetch("seed_name")
    result.fetch("recommendations").each do |candidate|
      match, owned = local_artist(candidate, source)
      if match
        @local << Card.new(candidate, match)
      elsif !owned
        @external << Card.new(candidate, nil)
      end
    end
  end

  private

  def local_artist(candidate, source)
    entries=LocalMusicIdentity.artist_entries(source.key,candidate.fetch("artist_id"))
    exact=entries.find(&:available?)
    [exact&.display_artist, entries.any?]
  end
end
