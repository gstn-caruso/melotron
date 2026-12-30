class MoviePreferencesController < ApplicationController
  def update
    # A form from profile A must not mutate profile B after switching profiles.
    return head :forbidden unless params[:profile_id].to_s == current_profile.id.to_s

    operation = params[:operation].presence_in(ProfileMoviePreferences::OPERATIONS)
    return head :unprocessable_content unless operation

    movies = operation == "restore" ? MediaItem.where(source_key: source.key) : items
    movie = movies.where(kind: MediaItem::VIDEO_KINDS).find(params[:id])
    navigation = SagaNavigation.for_item(movie, params, hidden_ids: movie_preferences.hidden_ids)
    series_context = SeriesPlaybackContext.for(movie, params, hidden_ids: movie_preferences.hidden_ids) unless navigation
    activity = movie_preferences.update!(movie, operation)

    respond_to do |format|
      format.json { render json: { reaction: activity.movie_reaction, hidden: activity.movie_hidden? } }
      format.html do
        destination = if operation == "hide"
          hide_destination(movie, navigation, series_context)
        elsif operation == "restore" && params[:from] == "profile"
          hidden_movies_profiles_path
        else
          media_item_path(movie, **(navigation&.item_params || series_context&.playback_params || {}))
        end
        redirect_to destination, status: :see_other
      end
    end
  end

  private

  def hide_destination(movie, navigation, series_context)
    return catalog_saga_path(navigation.saga, **navigation.saga_params) if navigation
    if movie.media_collection&.kind == "series"
      return media_collection_path(movie.media_collection, temporada: series_context&.section || movie.season&.to_s)
    end

    movie_category_path(movie)
  end

  def movie_category_path(movie)
    links = catalog_navigation.folder_links
    if CatalogClassification.anime_folder?(movie.category)
      tab = CatalogClassification.tab_for(movie.kind) || "videos"
      return browse_path(tipo: tab, carpeta: links.find { |link| link.tab == tab }&.folder,
        categoria: t("catalog.genre_groups.anime"))
    end

    folder = links.find { |link| link.folder == movie.category }
    return browse_path(tipo: (CatalogClassification.tab_for(movie.kind) || "videos")) unless folder

    browse_path(**{ tipo: folder.tab, carpeta: folder.folder }.compact)
  end
end
