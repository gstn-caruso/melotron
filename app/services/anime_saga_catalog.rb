# A read-only projection of saga membership for the Anime catalog. Individual
# items remain available when they have no visible membership in a shown saga.
class AnimeSagaCatalog
  Card = Data.define(:saga, :members, :matching_entries)

  def initialize(source_key:, folder:, items:, collections:)
    @folder = folder
    memberships = CatalogSagaMember.where.not(decision: "excluded")
    anime_memberships = memberships.where(media_item_id: items.select(:id)).or(memberships.where(media_collection_id: collections.select(:id)))
    @groups = CatalogSaga.in_source_key(source_key).where(id: anime_memberships.select(:catalog_saga_id)).includes(members: [:media_item, :media_collection]).filter_map do |saga|
      members = saga.visible_members
      anime_entries = members.map(&:entry).select { |entry| entry.category == @folder }
      [saga, members, anime_entries] if anime_entries.any?
    end
    @entries = @groups.flat_map(&:last).uniq
    # Other-category members may supply the saga's chosen artwork, but
    # only Anime entries are considered for catalog facets and order.
    artwork_entries = @groups.flat_map { |_, members, _| members.map(&:entry) }.reject { |entry| entry.kind == "episode" }
    (@entries + artwork_entries).uniq.group_by(&:class).each do |model, entries|
      ActiveRecord::Associations::Preloader.new(records: entries, associations: model.catalog_metadata_identity_associations).call
    end
  end

  attr_reader :entries

  def matching_cards(facets:, category:)
    @groups.filter_map do |saga, members, entries|
      matching = entries.select { |entry| (!category || entry.category == category) && (!facets || facets.include?(entry)) }
      Card.new(saga: saga, members: members, matching_entries: matching) if matching.any?
    end
  end

  def order(cards, sort:, scores:)
    cards.sort_by do |card|
      value = case sort
      when "year" then card.matching_entries.filter_map(&:display_year).max
      when *CatalogScores::ORDERS then card.matching_entries.filter_map { |entry| scores[entry] }.max
      end
      [value ? -value : Float::INFINITY, MediaText.normalize(card.saga.display_title), card.saga.id]
    end
  end

  def without_grouped(sections, cards)
    grouped = cards.flat_map { |card| card.members.map(&:entry) }.to_set
    sections.map { |label, entries| [label, entries.reject { |entry| grouped.include?(entry) }] }
  end
end
