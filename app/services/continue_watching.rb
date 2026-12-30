class ContinueWatching
  def initialize(profile:, items:)
    @profile = profile
    @items = items
  end

  def entries
    screen_items = HomeTheme.enabled? ? HomeThemeCatalog.playable(@items) : @items.where(kind: MediaItem::SCREEN_KINDS)
    activities = @profile.media_activities.continue_watching.where(movie_hidden: false).where(media_item_id: screen_items.select(:id))
      .includes(media_item: :media_collection).order(played_at: :desc, id: :desc)
    return activities.limit(8) unless HomeTheme.enabled?

    seen = Set.new
    activities.lazy.select do |activity|
      HomeThemeCatalog.continuable?(activity.media_item) && seen.add?(HomeThemeCatalog.reference_for(activity.media_item))
    end.first(8)
  end
end
