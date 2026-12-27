class ProfileFavorites
  def initialize(profile)
    @profile = profile
  end

  def set_item(item, favorite: nil)
    update_favorite do
      activity = @profile.media_activities.create_or_find_by!(media_item: item)
      activity.with_lock do
        activity.update!(favorite: favorite.nil? ? !activity.favorite? : favorite)
        activity.favorite?
      end
    end
  end

  def set_collection(collection, favorite:)
    update_favorite do
      favorites = @profile.collection_favorites
      if favorite
        favorites.create_or_find_by!(media_collection: collection)
      else
        favorites.where(media_collection: collection).delete_all
      end
      favorite
    end
  end

  def set_concert(concert, favorite:)
    update_favorite do
      favorites = @profile.concert_favorites
      if favorite
        favorites.create_or_find_by!(media_item: concert.first_video)
      else
        favorites.where(media_item_id: concert.video_ids).delete_all
      end
      favorite
    end
  end

  private

  def update_favorite
    result = @profile.with_lock do
      value = yield
      @profile.increment!(:favorites_revision)
      value
    end
    FavoriteCatalog.evict(@profile.id)
    result
  end
end
