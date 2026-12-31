# A poster is a clearly identified substitute for a missing portrait, never
# a source of person identity. Reuse the verified, profile-visible filmography.
class CatalogDirectorCard
  Poster = Data.define(:entry, :route_params)
  attr_reader :director, :biography, :facts, :portrait, :poster
  delegate :identity, :name, to: :director

  def self.build(directors, items:, source:)
    cards = directors.map { |director| new(director) }
    missing = cards.reject(&:portrait)
    ids = missing.flat_map { |card| card.director.work_ids.to_a }.uniq
    return cards if ids.empty?

    works = items.where(kind: "movie", id: ids).with_catalog_metadata_identities.index_by(&:id)
    missing.each { |card| card.select_poster(works, source: source) }
    cards
  end

  def initialize(director)
    @director = director
    @biography = CatalogPersonProfile.new(identity)
    @facts = biography.details
    @portrait = biography.portrait(facts)
  end

  def select_poster(works, source:)
    candidates = director.work_ids.filter_map { |id| works[id] }.select do |entry|
      entry.catalog_directors.any? { |credit| ScreenPersonIdentity.from_credit(credit) == identity }
    end
    @poster = candidates.sort_by { |entry| popularity(entry) }.lazy.filter_map do |entry|
      route = CatalogSagaArtwork.new(entry).cover_route_params(verified_source: source)
      Poster.new(entry, route) if route
    end.first
  end

  private

  def popularity(entry)
    imdb = entry.imported_metadata.fetch("imdb", {})
    match = entry.official_imdb_match
    canonical_id = entry.catalog_imdb_id
    verified_id = match&.imdb_id || entry.manually_confirmed_imdb_id
    votes = imdb["num_votes"] if verified_id && verified_id == canonical_id && imdb["input_id"] == verified_id
    votes = nil unless votes.is_a?(Integer) && votes.positive?
    rating = match && match.imdb_id != canonical_id ? entry.current_imdb_rating : entry.imdb_score
    [-(votes || 0), -rating.to_f, MediaText.normalize(entry.display_title), entry.id]
  end
end
