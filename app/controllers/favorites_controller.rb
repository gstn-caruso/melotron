class FavoritesController < ApplicationController
  def item
    item = items.find(params[:id])
    favorite = requested_state
    return head :unprocessable_content if favorite.nil? && params.key?(:favorite)

    favorite = update_favorite do
      activity = current_profile.media_activities.create_or_find_by!(media_item: item)
      activity.with_lock do
        activity.update!(favorite: favorite.nil? ? !activity.favorite? : favorite)
        activity.favorite?
      end
    end
    respond_with_favorite(favorite, media_item_path(item))
  end

  def collection
    collection = collections.find(params[:id])
    favorite = requested_state
    return head :unprocessable_content if favorite.nil?

    favorites = current_profile.collection_favorites
    update_favorite do
      if favorite
        favorites.create_or_find_by!(media_collection: collection)
      else
        favorites.where(media_collection: collection).delete_all
      end
    end
    respond_with_favorite(favorite, media_collection_path(collection))
  end

  def concert
    favorite = requested_state
    return head :unprocessable_content if favorite.nil?

    concert = ConcertCatalog.new(items: items).find(params[:id])
    return head :not_found unless concert

    favorites = current_profile.concert_favorites
    update_favorite do
      if favorite
        favorites.create_or_find_by!(media_item: concert.first_video)
      else
        favorites.where(media_item_id: concert.video_ids).delete_all
      end
    end
    respond_with_favorite(favorite, browse_path(tipo: "concerts", recital: concert.first_video.id))
  end

  private

  def update_favorite
    result = current_profile.with_lock do
      value = yield
      current_profile.increment!(:favorites_revision)
      value
    end
    FavoriteCatalog.evict(current_profile.id)
    result
  end

  def requested_state
    case params[:favorite].to_s
    when "true" then true
    when "false" then false
    end
  end

  def respond_with_favorite(favorite, fallback)
    if request.format.json?
      payload = { favorite: favorite }
      if FavoriteCatalog::KINDS.key?(params[:tab])
        payload[:section] = render_to_string(partial: "catalog/browse_favorites", formats: [:html],
          locals: { favorites: favorite_catalog, tab: params[:tab] })
      end
      render json: payload
    else
      redirect_back fallback_location: fallback, status: :see_other
    end
  end
end
