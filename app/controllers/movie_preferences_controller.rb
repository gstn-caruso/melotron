class MoviePreferencesController < ApplicationController
  def update
    # A form from profile A must not mutate profile B after switching profiles.
    return head :forbidden unless params[:profile_id].to_s == current_profile.id.to_s

    operation = params[:operation].presence_in(ProfileMoviePreferences::OPERATIONS)
    return head :unprocessable_content unless operation

    movies = operation == "restore" ? MediaItem.where(source_key: source.key) : items
    movie = movies.where(kind: "movie").find(params[:id])
    activity = movie_preferences.update!(movie, operation)

    respond_to do |format|
      format.json { render json: { reaction: activity.movie_reaction, hidden: activity.movie_hidden? } }
      format.html do
        destination = if operation == "hide"
          movie_category_path(movie)
        elsif operation == "restore" && params[:from] == "profile"
          hidden_movies_profiles_path
        else
          navigation = SagaNavigation.for_item(movie, params, hidden_ids: movie_preferences.hidden_ids)
          media_item_path(movie, **(navigation&.item_params || {}))
        end
        redirect_to destination, status: :see_other
      end
    end
  end

  private

  def movie_category_path(movie)
    links = catalog_navigation.folder_links
    if CatalogClassification.anime_folder?(movie.category)
      return browse_path(tipo: "movies", carpeta: links.find { |link| link.tab == "movies" }&.folder,
        categoria: t("catalog.genre_groups.anime"))
    end

    folder = links.find { |link| link.folder == movie.category }
    return browse_path(tipo: "movies") unless folder

    browse_path(**{ tipo: folder.tab, carpeta: folder.folder }.compact)
  end
end
