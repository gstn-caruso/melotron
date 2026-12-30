class ApplicationController < ActionController::Base
  around_action :use_locale
  before_action :prevent_shared_cache
  before_action :require_user
  helper_method :current_profile, :catalog_navigation, :favorite_selection, :catalog_status, :administration_allowed?, :performance_allowed?

  rescue_from MediaSource::Unavailable do |error|
    render plain: error.message, status: :not_found
  end

  private

  def use_locale(&action)
    preferences = request.headers["Accept-Language"].to_s.split(",").filter_map do |entry|
      language, weight = entry.strip.split(";q=", 2)
      base = language.to_s.downcase.split(/[-_]/).first
      priority = weight ? Float(weight, exception: false) : 1.0
      [base, priority] if %w[es en].include?(base) && priority&.positive?
    end
    locale = preferences.max_by(&:last)&.first || I18n.default_locale
    I18n.with_locale(locale, &action)
  end

  def current_profile
    return @current_profile if defined?(@current_profile)

    profile = Profile.find_by(id: session[:profile_id]) if session[:profile_id]
    @current_profile = if profile && (!profile.password_digest? ||
      ProfilePasswordProof.valid?(profile, session[:admin_password_proof]))
      profile
    end
  end

  def require_user
    return if current_profile

    previous_profile_id = session[:profile_id]
    reset_session if previous_profile_id
    return head :unauthorized if request.format.json?

    redirect_to sign_in_path(perfil: previous_profile_id), status: request.get? || request.head? ? :found : :see_other
  end

  def start_profile_session(profile, password_authenticated: false)
    reset_session
    session[:profile_id] = profile.id
    session[:admin_password_proof] = ProfilePasswordProof.for(profile) if password_authenticated
    @current_profile = profile
  end

  def profile_password_verified?
    ProfilePasswordProof.valid?(current_profile, session[:admin_password_proof])
  end

  def administration_allowed?
    AdminAccess.new(profile: current_profile, password_proof: session[:admin_password_proof]).allowed?
  end

  def performance_allowed?
    MelotronPerformance.enabled? && LocalPerformanceAccess.new(request).allowed?
  end

  def source
    @source ||= MediaSource.new
  end

  def library_folders
    @library_folders ||= LibraryIndex.folders_for(source)
  end

  def items
    MediaItem.in_source(source)
  end

  def movie_preferences
    @movie_preferences ||= ProfileMoviePreferences.new(current_profile)
  end

  def visible_items
    movie_preferences.visible_items(items)
  end

  def collections
    MediaCollection.in_source(source)
  end

  def catalog_status
    @catalog_status ||= CatalogStatus.new(source: source)
  end

  def catalog_navigation
    @catalog_navigation ||= CatalogNavigation.new(folders: library_folders)
  end

  def navigate_catalog(**context)
    @catalog_navigation = CatalogNavigation.new(folders: library_folders, **context)
  end

  def favorite_catalog
    @favorite_catalog ||= FavoriteCatalog.new(profile: current_profile, source: source, items: visible_items, collections: collections)
  end

  def favorite_selection
    @favorite_selection
  end

  def load_favorite_selection
    @favorite_selection = ProfileFavoriteSelection.load(current_profile)
  end

  def load_discussion(title)
    @discussion = MediaDiscussion.new(title, profile: current_profile, before: params[:comentarios_antes])
  end

  def load_external_scores(title)
    @official_imdb = title.official_imdb_match
    @imdb_id = title.catalog_imdb_id
    @current_imdb_rating = title.current_imdb_rating
    metadata = title.imported_metadata.fetch("imdb", {})
    @imdb_metadata = metadata if @imdb_id && metadata["input_id"] == @imdb_id && (@official_imdb || @current_imdb_rating)
    @imdb = ImdbItems.match(title, current_profile.imdb_import, imdb_id: @imdb_id) if @imdb_id || title.imdb_name_match_allowed?
    @imdb_id ||= @imdb&.fetch("id")
    @film_sources = title.external_film_sources
  end

  def load_catalog_details(entry)
    @catalog_details = entry.catalog_details
    @related_entries = if %w[album track].include?(entry.kind)
      LocalMusicRelationPlan.cards_for(entry,source:source)
    else
      RelatedMedia.new(source, items: visible_items).for(entry)
    end
    load_research_recommendations(entry)
  end

  def load_research_recommendations(entry)
    discoveries = ExternalWorkDiscoveries.new(entry, visible_items: visible_items)
    @external_discoveries = discoveries.cards
    @local_research_discoveries = discoveries.local_cards
  end

  def prevent_shared_cache
    response.headers["Cache-Control"] = "no-store"
  end
end
