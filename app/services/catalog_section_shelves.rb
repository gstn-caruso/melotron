require "digest"

# Shared projection: the design job and landing renderer speak the same
# stable shelf keys and typed references. It never looks at profile history.
class CatalogSectionShelves
  CANDIDATE_LIMIT = 24
  Shelf = Data.define(:key, :title, :entries)

  attr_reader :shelves

  def initialize(shelves)
    @shelves = shelves.reject { |shelf| shelf.entries.empty? }.freeze
  end

  def self.home(catalog:, sagas: nil, previews: nil)
    sagas ||= catalog.saga_cards
    previews ||= catalog.editorial_previews(limit: CANDIDATE_LIMIT)
    new([saga_shelf(sagas), *previews.map { |preview| Shelf.new(key: "home:#{preview.key}", title: preview.title, entries: preview.preview_entries) }])
  end

  def self.browse(listing:, filter:)
    genre = listing.genre_shelves.map { |label, entries| shelf("genre", label, entries) }
    sections = listing.sections.map { |label, entries| shelf("catalog", label, entries) }
    new([saga_shelf(listing.sagas), *genre, *sections])
  end

  def self.concerts(sections:)
    new(sections.map { |label, entries| shelf("concert", label, entries) })
  end

  def self.shelf(namespace, label, entries)
    Shelf.new(key: "#{namespace}:#{Digest::SHA256.hexdigest(label.to_s).first(16)}", title: label.to_s, entries: entries)
  end

  def self.saga_shelf(cards)
    Shelf.new(key: "sagas", title: I18n.t("sagas.title"), entries: cards)
  end

  def self.reference(entry)
    case entry
    when MediaItem then "item:#{entry.id}"
    when MediaCollection then "collection:#{entry.id}"
    when CatalogSagaProjection::Card then "saga:#{entry.saga.id}"
    when ConcertCatalog::Concert then "item:#{entry.first_video.id}"
    end
  end
end
