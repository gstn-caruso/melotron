class ConcertFavorite < ApplicationRecord
  belongs_to :profile
  belongs_to :media_item

  Membership = Data.define(:keys, :legacy_video_ids) do
    def empty?
      keys.empty? && legacy_video_ids.empty?
    end

    def include?(concert)
      keys.include?(concert.identity) || concert.known_video_ids.any? { |id| legacy_video_ids.include?(id) }
    end
  end

  scope :for_concert, ->(concert) {
    where(concert_key: concert.identity).or(where(concert_key: nil, media_item_id: concert.known_video_ids))
  }

  def self.membership
    keys = Set.new
    legacy_video_ids = Set.new
    pluck(:concert_key, :media_item_id).each do |key, id|
      key ? keys.add(key) : legacy_video_ids.add(id)
    end
    Membership.new(keys, legacy_video_ids)
  end
end
