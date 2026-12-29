class ContinueWatching
  def initialize(profile:, items:)
    @profile = profile
    @items = items
  end

  def entries
    screen_items = @items.where(kind: MediaItem::SCREEN_KINDS)
    @profile.media_activities.continue_watching.where(movie_hidden: false).where(media_item_id: screen_items.select(:id))
      .includes(media_item: :media_collection).order(played_at: :desc, id: :desc).limit(8)
  end
end
