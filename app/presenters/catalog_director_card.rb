# A poster is a clearly identified substitute for a missing portrait, never
# a source of person identity. Reuse the verified, profile-visible filmography.
class CatalogDirectorCard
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
    @poster = candidates.sort_by { |entry| popularity(entry) }.find do |entry|
      CatalogCoverArtwork.new(entry, source: source).path
    end
  end

  private

  def popularity(entry)
    [-entry.verified_imdb_votes.to_i, -entry.imdb_score.to_f, MediaText.normalize(entry.display_title), entry.id]
  end
end
