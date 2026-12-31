class CatalogController < ApplicationController
  before_action :load_favorite_selection, except: :history

  def index
    return browse if filtered_index?

    @source_configured = source.configured?
    unless params.key?(:categoria)
      people = CatalogPeople.new(items: visible_items, collections: collections)
      @home_directors = CatalogPersonCard.build(people.featured_directors, role: "director", items: visible_items, collections: collections, source: source)
      @home_cast = CatalogPersonCard.build(people.featured_cast, role: "cast", items: visible_items, collections: collections, source: source)
    end
    return themed_home if HomeTheme.enabled?
    catalog = HomeCatalog.new(items: visible_items, collections: collections, source_key: source.key, hidden_movie_ids: movie_preferences.hidden_ids)
    return render_home_category(catalog) if params.key?(:categoria)

    @home_sagas = catalog.saga_cards
    screen_items = visible_items.where(kind: %w[movie episode])
    @cinema_home = @home_sagas.any? || screen_items.exists? || collections.where(kind: "series").exists?
    @featured = catalog.featured unless @cinema_home
    return unless @cinema_home || @featured

    @continue = ContinueWatching.new(profile: current_profile, items: visible_items).entries if @cinema_home
    payload = published_section_plan("home")
    pinned = Array(@continue).map { |activity| HomeThemeCatalog.reference_for(activity.media_item) }
    @home_categories = catalog.editorial_previews(limit: payload ? CatalogSectionShelves::CANDIDATE_LIMIT : HomeCatalog::SHELF_SIZE, pinned: pinned)
    if payload
      shelves = CatalogSectionShelves.home(catalog: catalog, sagas: @home_sagas, previews: @home_categories)
      compose_sections(shelves, payload, pinned: Array(@continue).map { |activity| CatalogSectionShelves.reference(activity.media_item) })
    end
  end

  def legacy_browse
    path = catalog_home_path
    path += "?#{request.query_string}" if request.query_string.present?
    redirect_to(path, allow_other_host: false)
  end

  def browse
    @browse_filter = browse_filter
    return head :not_found unless @browse_filter.valid?
    if @browse_filter.searching? || (@browse_filter.tab.nil? && @browse_filter.folder.nil?)
      return redirect_to catalog_search_path(**params.permit(:q, :tipo, :carpeta, :categoria, :orden).to_h.symbolize_keys)
    end

    if CatalogClassification.anime_folder?(@browse_filter.folder)
      tab = @browse_filter.tab.presence_in(%w[movies series]) || "series"
      canonical = catalog_navigation.folder_links.find { |link| link.tab == tab }
      return redirect_to browse_path(**params.permit(:orden, :vista, *CatalogFacets::PARAMETERS).to_h.symbolize_keys,
        tipo: tab, carpeta: canonical&.folder, categoria: I18n.t("catalog.genre_groups.anime"))
    end

    @folder = @browse_filter.folder
    catalog = CatalogBrowse.new(@browse_filter, items: visible_items, collections: collections,
      activities: current_profile.media_activities)
    return browse_concerts(catalog) if @browse_filter.concerts?

    navigate_catalog(folder: @folder, tab: @browse_filter.tab, browsing: true)
    @listing = catalog.listing
    if (payload = landing_section_plan)
      compose_sections(CatalogSectionShelves.browse(listing: @listing, filter: @browse_filter), payload)
    end
    if @browse_filter.music? && @listing.category.blank?
      @music_playlists = current_profile.playlists.in_source(source).select(:id, :title).order(:title, :id)
    end
    render :browse
  end

  def search
    @browse_filter = browse_filter
    return head :not_found unless @browse_filter.valid?

    navigate_catalog(search: true)
    if @browse_filter.searching?
      @listing = CatalogBrowse.new(@browse_filter, items: visible_items, collections: collections,
        activities: current_profile.media_activities).listing
    end
  end

  def artist
    music = MusicCatalog.new(items: items, collections: collections, activities: current_profile.media_activities)
    @artist = music.artist(params[:nombre])
    return head :not_found unless @artist

    @tab = "music"
    navigate_catalog(tab: @tab)
    @artist_research = ArtistResearchDiscoveries.new(@artist, source)
    @artist_decades = @artist.decades
    @artist_decade = params[:decada].presence_in(@artist_decades.keys.map { |year| year&.to_s || "sin-fecha" })
    @artist_albums = if @artist_decade
      @artist_decades.slice(Integer(@artist_decade, exception: false))
    else
      @artist_decades
    end
    @audio_formats = AudioFormats.for_entries(@artist_albums.values.flatten + @artist.tracks, items: items)
    @artist_durations = MediaProbe.new(source).audio_durations(@artist.available_tracks, cached_only: true)
    @artist_total_duration = @artist_durations.values.sum if @artist_durations.present? && @artist_durations.values.all?
    @artist_top_tracks = @artist.top_tracks
    @artist_suggested_tracks = @artist.suggested_tracks if @artist_top_tracks.empty?
  end

  def person
    identity = ScreenPersonIdentity.parse("provider" => params[:provider], "id" => params[:id])
    @person = CatalogPeople.new(items: visible_items, collections: collections).find(identity, role: params[:rol].presence_in(ScreenPersonIdentity::ROLES))
    return head :not_found unless @person

    if @person.works.fetch("director", []).any?
      @director_related = DirectorRelationPlan.cards_for(source: source, identity: identity, items: visible_items, series: collections)
      @director_public = DirectorPublicDiscoveries.new(source: source, identity: identity, visible_items: visible_items, series: collections).result
      @director_related = (@director_related + @director_public.local_related).uniq { |entry, _| [entry.kind, entry.id] }
    end
    navigate_catalog
  end

  def person_portrait
    identity = ScreenPersonIdentity.parse("provider" => params[:provider], "id" => params[:id])
    return head :not_found unless identity&.provider == "wikidata"
    person = CatalogPeople.new(items: visible_items, collections: collections).find(identity)
    return head :not_found unless person
    bytes = CatalogPersonProfile.new(identity).portrait_bytes
    return head :not_found unless bytes
    send_data bytes, type: "image/webp", disposition: "inline"
  end

  def album
    @collection = Album.in_source(source).find(request.path_parameters.fetch(:id))
    @tab = "music"
    @album_playback = AlbumPlayback.new(album: @collection, profile: current_profile, source: source)
    load_catalog_details(@collection)
    navigate_catalog(folder: @collection.category, tab: @tab)
  end

  def collection
    @collection = if request.path_parameters.key?(:slug)
      slug = request.path_parameters.fetch(:slug)
      raise ActiveRecord::RecordNotFound unless SeriesSlug.valid?(slug)

      Series.in_source(source).find_by!(series_slug: slug)
    else
      collections.find(request.path_parameters.fetch(:id))
    end
    if request.path_parameters[:id] && (@collection.kind == "album" || (@collection.kind == "series" && @collection.series_slug.present?))
      path = media_collection_path(@collection)
      path += "?#{request.query_string}" if request.query_string.present?
      return redirect_to(path, allow_other_host: false)
    end
    @tab = "series"
    @saga_navigation = SagaNavigation.for_series(@collection, params, hidden_ids: movie_preferences.hidden_ids)
    @catalog_details = @collection.catalog_details
    @entries = movie_preferences.visible_items(@collection.available_items).includes(:file_metadata, :imdb_title_match, :imdb_match_decisions, media_collection: :imdb_match_decisions).load
    ratings = ImdbEpisodeRatings.new(@collection, @entries)
    @progress = current_profile.media_activities.where(media_item_id: @entries.select(:id)).index_by(&:media_item_id)
    @episodes = SeriesEpisodes.new(@collection, entries: @entries, progress: @progress, ratings: ratings, requested: (params[:temporada].presence || @saga_navigation&.series_section(@collection)).to_s)
    @saga_navigation = @saga_navigation&.with_series_rows(@episodes.rows)
    @series_sagas = CatalogSaga.in_source_key(@collection.source_key).joins(:members)
      .where(catalog_saga_members: { media_collection_id: @collection.id, role: "series" })
      .where.not(catalog_saga_members: { decision: "excluded" }).distinct.order(:title)
      .includes(members: [:media_item, :media_collection]).select(&:qualified?)
    film_ids = CatalogSagaMember.where(catalog_saga_id: @series_sagas.map(&:id), role: "movie")
      .where.not(decision: "excluded").select(:media_item_id)
    @saga_films = visible_items.where(kind: "movie", id: film_ids).with_catalog_metadata_identities.order_display_title.load
    load_discussion(@collection)
    load_external_scores(@collection)
    load_research_recommendations(@collection)
    navigate_catalog(folder: @collection.category, tab: @tab, saga_navigation: @saga_navigation)
  end

  def favorites
    @tab = "browse"
    navigate_catalog(tab: @tab)
    @entries = favorite_catalog.entries
    @progress = favorite_catalog.activities
    @first_favorite = favorite_catalog.first_playback_item
  end

  def history
    @source_key = source.key
    @listened_tracks = params[:tipo] == "music"
    activities = current_profile.media_activities.includes(media_item: :media_collection)
    @entries = if @listened_tracks
      activities.listened.order(Arel.sql("last_listened_at DESC"), id: :desc).to_a
    else
      PlaybackHistory.new(current_profile).events
    end
  end

  private

  # A category by itself is a shelf of the global editorial index. Explicit
  # library selectors use the same index URL but its catalogue listing.
  def filtered_index?
    (%i[tipo carpeta q vista orden recital] + CatalogFacets::PARAMETERS).any? { |key| params.key?(key) }
  end

  def themed_home
    @continue = ContinueWatching.new(profile: current_profile, items: visible_items).entries
    pinned = @continue.map { |activity| HomeThemeCatalog.reference_for(activity.media_item) }
    catalog = HomeThemeCatalog.new(items: visible_items, collections: collections, pinned: pinned,
      source_key: source.key, hidden_ids: movie_preferences.hidden_ids)
    return render_home_category(catalog) if params.key?(:categoria)

    @cinema_home = catalog.present? || @continue.any?
    @home_sagas = catalog.saga_cards
    @home_categories = catalog.editorial_previews
  end

  def published_section_plan(surface)
    CatalogSectionPlan.published_for(source_key: source.key, surface: surface, locale: I18n.locale.to_s) if surface
  end

  def landing_section_plan
    # A user-selected view, filter, sort or query is a catalogue request,
    # not a request for editorial composition.
    return unless params.values_at(:vista, :orden, :categoria).all?(&:blank?) &&
      @browse_filter.advanced.values.all?(&:blank?) && !@browse_filter.searching?

    published_section_plan(CatalogSectionShelves.surface_for(@browse_filter, folders: library_folders))
  end

  def compose_sections(shelves, payload, pinned: [])
    @section_composition = CatalogSectionComposition.new(shelves: shelves.shelves, payload: payload,
      pinned: pinned, reference: CatalogSectionShelves.method(:reference))
  end

  def browse_filter
    CatalogBrowseFilter.new(tab: params[:tipo], query: params[:q], folder: params[:carpeta],
      category: params[:categoria], order: params[:orden], view: params[:vista], folders: library_folders,
      advanced: params.permit(*CatalogFacets::PARAMETERS).to_h.symbolize_keys)
  end

  def browse_concerts(catalog)
    @concert_view = @browse_filter.concert_view
    @category = @browse_filter.concert_category
    concerts = catalog.concerts
    if params.key?(:recital)
      @concert = concerts.find(params[:recital])
      return head :not_found unless @concert

      navigate_catalog(folder: @folder || @concert.first_video.category, tab: @browse_filter.tab, browsing: true)
      render :concert
    else
      navigate_catalog(folder: @folder || @category, tab: @browse_filter.tab, browsing: true)
      @concert_facets = catalog.concert_facets(concerts)
      @concert_sections = concerts.sections(@concert_view, facets: @concert_facets)
      if (payload = landing_section_plan)
        compose_sections(CatalogSectionShelves.concerts(sections: @concert_sections), payload)
      end
      render :concerts
    end
  end

  def render_home_category(catalog)
    @home_category = catalog.category(params[:categoria])
    return head :not_found unless @home_category

    navigate_catalog(home_category: @home_category)
    @entries = @home_category.entries
    @audio_formats = AudioFormats.for_entries(@entries, items: items)
    render :home_category
  end
end
