# The Home saga shelf is a supplement to the individual catalogue. Only
# genuinely qualified, available sagas are shown with profile-visible works.
class CatalogSagaProjection
  Card = Data.define(:saga, :members)

  def initialize(source_key:, items:, collections:, hidden_movie_ids: Set.new)
    memberships = CatalogSagaMember.where.not(decision: "excluded")
    matching = memberships.where(media_item_id: items.select(:id)).or(memberships.where(media_collection_id: collections.select(:id)))
    membership_ids = matching.pluck(:catalog_saga_id, :id).group_by(&:first).transform_values { |rows| rows.map(&:last).to_set }
    groups = CatalogSaga.in_source_key(source_key).where(id: membership_ids.keys).includes(members: [:media_item, :media_collection]).filter_map do |saga|
      members = saga.visible_members
      [saga, members] if members.any? { |member| membership_ids.fetch(saga.id).include?(member.id) }
    end

    artwork_entries = groups.flat_map { |_, members| members.map(&:entry) }.reject { |entry| entry.kind == "episode" }
    artwork_entries.uniq.group_by(&:class).each do |model, entries|
      ActiveRecord::Associations::Preloader.new(records: entries, associations: model.catalog_metadata_identity_associations).call
    end

    # Filtering a member for one profile doesn't change shared saga eligibility.
    @cards = groups.filter_map do |saga, members|
      next unless saga.qualified?(members)

      visible = members.reject { |member| hidden_movie_ids.include?(member.media_item_id) }
      Card.new(saga: saga, members: visible) if visible.any?
    end.sort_by { |card| [MediaText.normalize(card.saga.display_title), card.saga.id] }
  end

  attr_reader :cards
end
