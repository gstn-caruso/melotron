class ProfileFavorites
  def initialize(profile)
    @profile = profile
  end

  def set_item(item, favorite: nil)
    update_favorite do
      activity = @profile.media_activities.create_or_find_by!(media_item: item)
      activity.with_lock do
        state = favorite.nil? ? !activity.favorite? : favorite
        changed = activity.favorite? != state
        activity.update!(favorite: state) if changed
        [state, changed]
      end
    end
  end

  def set_collection(collection, favorite:)
    favorites = @profile.collection_favorites.where(media_collection: collection)
    set_membership(favorites, { media_collection: collection }, favorite)
  end

  def set_concert(concert, favorite:)
    favorites = @profile.concert_favorites.for_concert(concert)
    # Retain the original recording reference for compatibility with older releases.
    set_membership(favorites, { media_item: concert.first_video, concert_key: concert.identity }, favorite)
  end

  private

  def set_membership(favorites, attributes, favorite)
    update_favorite do
      changed = if favorite
        unless favorites.exists?
          favorites.create_or_find_by!(attributes)
          true
        end
      else
        favorites.delete_all.positive?
      end
      [favorite, changed]
    end
  end

  def update_favorite
    @profile.with_lock do
      state, changed = yield
      if changed
        @profile.increment!(:favorites_revision)
        ActiveRecord.after_all_transactions_commit { FavoriteCatalog.evict(@profile.id) }
      end
      state
    end
  end
end
