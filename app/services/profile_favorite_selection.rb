class ProfileFavoriteSelection
  def self.load(profile)
    new(item_ids: profile.media_activities.where(favorite: true).pluck(:media_item_id),
      collection_ids: profile.collection_favorites.pluck(:media_collection_id),
      concerts: profile.concert_favorites.membership)
  end

  def initialize(item_ids:, collection_ids:, concerts:)
    @item_ids = item_ids.to_set
    @collection_ids = collection_ids.to_set
    @concerts = concerts
  end

  def item?(item)
    @item_ids.include?(item.id)
  end

  def collection?(collection)
    @collection_ids.include?(collection.id)
  end

  def concert?(concert)
    @concerts.include?(concert)
  end
end
