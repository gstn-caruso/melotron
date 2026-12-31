# A poster is a clearly identified substitute for a missing portrait, never
# a source of person identity. Reuse the verified, profile-visible filmography.
class CatalogPersonCard
  attr_reader :person, :biography, :facts, :portrait, :poster
  delegate :identity, :name, to: :person

  def self.build(people, role:, items:, collections:, source:)
    cards = people.map { |person| new(person, role: role) }
    missing = cards.reject(&:portrait)
    refs = missing.flat_map { |card| card.person.work_refs.to_a }.uniq
    return cards if refs.empty?

    movies = refs.filter_map { |kind, id| id if kind == "movie" }
    series = refs.filter_map { |kind, id| id if kind == "series" }
    works = {}
    items.where(kind: "movie", id: movies).with_catalog_metadata_identities.each { |entry| works[[entry.kind, entry.id]] = entry } if movies.any?
    collections.where(kind: "series", id: series).with_catalog_metadata_identities.each { |entry| works[[entry.kind, entry.id]] = entry } if series.any?
    cover_available = {}
    missing.each { |card| card.select_poster(works, source: source, cover_available: cover_available) }
    cards
  end

  def initialize(person, role:)
    @person, @role = person, role
    @biography = CatalogPersonProfile.new(identity)
    @facts = biography.details
    @portrait = biography.portrait(facts)
  end

  def select_poster(works, source:, cover_available:)
    candidates = person.work_refs.filter_map { |ref| works[ref] }.select do |entry|
      entry.screen_credits(@role).any? { |credit| ScreenPersonIdentity.from_credit(credit) == identity }
    end
    @poster = candidates.sort_by { |entry| popularity(entry) }.find do |entry|
      ref = [entry.kind, entry.id]
      cover_available.fetch(ref) { cover_available[ref] = CatalogCoverArtwork.new(entry, source: source).path.present? }
    end
  end

  private

  def popularity(entry)
    [-entry.verified_imdb_votes.to_i, -entry.imdb_score.to_f, MediaText.normalize(entry.display_title), entry.kind, entry.id]
  end
end
