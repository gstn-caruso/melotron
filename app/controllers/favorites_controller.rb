class FavoritesController < ApplicationController
  def item
    item = items.find(params[:id])
    favorite = requested_state
    return head :unprocessable_content if favorite.nil? && params.key?(:favorite)

    favorite = profile_favorites.set_item(item, favorite: favorite)
    respond_with_favorite(favorite, item, media_item_path(item))
  end

  def collection
    collection = collections.find(params[:id])
    favorite = requested_state
    return head :unprocessable_content if favorite.nil?

    profile_favorites.set_collection(collection, favorite: favorite)
    respond_with_favorite(favorite, collection, media_collection_path(collection))
  end

  def concert
    favorite = requested_state
    return head :unprocessable_content if favorite.nil?

    concert = ConcertCatalog.new(items: items).find(params[:id])
    return head :not_found unless concert

    profile_favorites.set_concert(concert, favorite: favorite)
    respond_with_favorite(favorite, concert, browse_path(tipo: "concerts", recital: concert.identity))
  end

  private

  def profile_favorites
    ProfileFavorites.new(current_profile)
  end

  def requested_state
    case params[:favorite].to_s
    when "true" then true
    when "false" then false
    end
  end

  def respond_with_favorite(favorite, entry, fallback)
    @tab = params[:tab].presence_in(FavoriteCatalog::KINDS.keys)
    @folder = params[:folder].presence_in(library_folders) if params[:folder].present?
    load_favorite_selection if @tab
    respond_to do |format|
      format.turbo_stream do
        @browse_favorites = favorite_catalog if @tab
        render "favorites/update", locals: { entry: entry, favorite: favorite }
      end
      format.json do
        payload = { favorite: favorite }
        if @tab
          payload[:section] = render_to_string(partial: "catalog/browse_favorites", formats: [:html],
            locals: { favorites: favorite_catalog, tab: @tab })
        end
        render json: payload
      end
      format.html { redirect_back fallback_location: fallback, status: :see_other }
    end
  end
end
