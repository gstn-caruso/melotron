# One read-only card per saga selected by its actual, available members.
# The supplied relations define which entries belong to the current surface.
class CatalogSagaProjection
  Card = Data.define(:saga, :members, :matching_entries)

  def initialize(source_key:, items:, collections:, preload_metadata: true, hidden_movie_ids: Set.new)
    memberships = CatalogSagaMember.where.not(decision: "excluded")
    matching = memberships.where(media_item_id: items.select(:id)).or(memberships.where(media_collection_id: collections.select(:id)))
    membership_ids = matching.pluck(:catalog_saga_id, :id).group_by(&:first).transform_values { |rows| rows.map(&:last).to_set }
    groups = CatalogSaga.in_source_key(source_key).where(id: membership_ids.keys).includes(members: [:media_item, :media_collection]).filter_map do |saga|
      members = saga.visible_members
      entries = members.select { |member| membership_ids.fetch(saga.id).include?(member.id) }.map(&:entry)
      [saga, members, entries] if entries.any?
    end
    matching_entries = groups.flat_map(&:last).uniq

    # Even a member from a different category can have the chosen artwork.
    artwork_entries = groups.flat_map { |_, members, _| members.map(&:entry) }.reject { |entry| entry.kind == "episode" }
    metadata_entries = preload_metadata ? matching_entries + artwork_entries : artwork_entries
    metadata_entries.uniq.group_by(&:class).each do |model, entries|
      ActiveRecord::Associations::Preloader.new(records: entries, associations: model.catalog_metadata_identity_associations).call
    end
    # Profile visibility does not redefine whether a shared saga is a saga.
    @groups = groups.filter_map do |saga, members, entries|
      next unless saga.qualified?(members)

      [saga, members.reject { |member| hidden_movie_ids.include?(member.media_item_id) }, entries]
    end
    @entries = @groups.flat_map(&:last).uniq
  end

  attr_reader :entries

  def matching_cards(facets: nil, category: nil, genres: nil, entries: nil)
    within = entries&.to_set
    @groups.filter_map do |saga, members, candidates|
      matching = candidates.select do |entry|
        (!within || within.include?(entry)) &&
          (!category || (genres ? genres.include?(entry, category) : entry.category == category)) &&
          (!facets || facets.include?(entry))
      end
      Card.new(saga: saga, members: members, matching_entries: matching) if matching.any?
    end
  end

  def order(cards, sort: nil, scores: nil)
    cards.sort_by do |card|
      value = case sort
      when "year" then card.matching_entries.filter_map(&:display_year).max
      when *CatalogScores::ORDERS then card.matching_entries.filter_map { |entry| scores[entry] }.max
      end
      [value ? -value : Float::INFINITY, MediaText.normalize(card.saga.display_title), card.saga.id]
    end
  end

  def grouped_entries(cards)
    cards.flat_map { |card| card.members.map(&:entry) }.to_set
  end

  def without_grouped(sections, cards)
    grouped = grouped_entries(cards)
    sections.map { |label, entries| [label, entries.reject { |entry| grouped.include?(entry) }] }
  end
end
