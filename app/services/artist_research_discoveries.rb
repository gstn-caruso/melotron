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
    key = ArtistCredit.new(candidate.fetch("name")).key
    id = candidate.fetch("artist_id")
    owned = false
    [MediaCollection.where(source_key: source.key, kind: "album"), MediaItem.where(source_key: source.key, kind: "track")].each do |scope|
      records = scope.where(artist_key: key).or(scope.where(manual_artist_key: key))
        .or(scope.where("json_extract(catalog_metadata, '$.sources.musicbrainz.credits.artist[0].musicbrainz_id') = ?", id))
      records.find_each do |entry|
        identity = MusicRecommendationSeeds.artist_for(entry)
        exact = identity&.first == id
        owned ||= exact || ArtistCredit.new(entry.display_artist).key == key
        return [entry.display_artist, true] if exact && entry.available?
      end
    end
    [nil, owned]
  end
end
