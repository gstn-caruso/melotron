class CatalogRecommendation < ApplicationRecord
  REFRESH_INTERVAL = 3.days

  belongs_to :profile

  scope :fresh_at, ->(time) { where("generated_at > ?", time - REFRESH_INTERVAL) }

  def fresh?(at: Time.current)
    generated_at > at - REFRESH_INTERVAL
  end

  def entries_for(tab, items:, collections:, concerts: [])
    references = selections.fetch(tab, [])
    grouped = references.group_by(&:first)
    matches = {
      "item" => items.where(id: grouped.fetch("item", []).map(&:last)).includes(:media_collection).index_by(&:id),
      "collection" => collections.where(id: grouped.fetch("collection", []).map(&:last)).index_by(&:id),
      "concert" => concerts.each_with_object({}) do |concert, by_reference|
        by_reference[concert.identity] = concert
        concert.known_video_ids.each { |id| by_reference[id] = concert }
      end
    }
    references.filter_map { |type, id| matches.fetch(type)[id] }
  end
end
