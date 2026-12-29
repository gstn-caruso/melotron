class CatalogController < ApplicationController
  before_action :load_favorite_selection, except: :history

  def index
    @source_configured = source.configured?
    catalog = HomeCatalog.new(items: items, collections: collections)
    return render_home_category(catalog) if params.key?(:categoria)

    screen_items = items.where(kind: %w[movie episode])
    @cinema_home = screen_items.exists? || collections.where(kind: "series").exists?
    @featured = catalog.featured unless @cinema_home
    return unless @cinema_home || @featured

    @home_categories = catalog.editorial_previews
    return unless @cinema_home

    @home_favorites = favorite_catalog.entries("movies") + favorite_catalog.entries("series")

    @continue = current_profile.media_activities.where(media_item_id: screen_items.select(:id), completed: false)
      .where("position > 0").includes(media_item: :media_collection).order(played_at: :desc, id: :desc).limit(8)
    @picks = Recommendations.new(current_profile, screen_items.includes(:media_collection)).picks
      .map(&:series_or_self).uniq
    @weekly_shelves = WeeklyCuration.new(current_profile, source).shelves
  end

  def browse
    @browse_filter = browse_filter
    return head :not_found unless @browse_filter.valid?
    if @browse_filter.searching? || (@browse_filter.tab.nil? && @browse_filter.folder.nil?)
      return redirect_to catalog_search_path(**params.permit(:q, :tipo, :carpeta, :categoria, :orden).to_h.symbolize_keys)
    end

    @folder = @browse_filter.folder
    catalog = CatalogBrowse.new(@browse_filter, items: items, collections: collections,
      activities: current_profile.media_activities)
    if @browse_filter.favorites?
      @browse_favorites = FavoriteCatalog.new(profile: current_profile, source: source,
        items: catalog.items, collections: catalog.collections)
    end
    return browse_concerts(catalog) if @browse_filter.concerts?

    navigate_catalog(folder: @folder, tab: @browse_filter.tab, browsing: true)
    @recommended_entries = browse_recommendations(catalog, tab: @browse_filter.tab) if @browse_favorites
    @listing = catalog.listing
  end

  def search
    @browse_filter = browse_filter
    return head :not_found unless @browse_filter.valid?

    navigate_catalog(search: true)
    if @browse_filter.searching?
      @listing = CatalogBrowse.new(@browse_filter, items: items, collections: collections,
        activities: current_profile.media_activities).listing
    end
  end

  def artist
    music = MusicCatalog.new(items: items, collections: collections, activities: current_profile.media_activities)
    @artist = music.artist(params[:nombre])
    return head :not_found unless @artist

    @tab = "music"
    navigate_catalog(tab: @tab)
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

  def collection
    @collection = collections.find(params[:id])
    navigate_catalog(folder: @collection.category)
    if @collection.kind == "album"
      @tab = "music"
      @album_playback = AlbumPlayback.new(album: @collection, profile: current_profile, source: source)
      load_catalog_details(@collection)
    else
      @tab = "series"
      @entries = @collection.available_items
      @progress = current_profile.media_activities.where(media_item_id: @entries.select(:id)).index_by(&:media_item_id)
      @first = @entries.first
      load_discussion(@collection)
      load_external_scores(@collection)
    end
  end

  def favorites
    @tab = "browse"
    navigate_catalog(tab: @tab)
    @entries = favorite_catalog.entries
    @progress = favorite_catalog.activities
    @first_favorite = favorite_catalog.playback_ids.first
  end

  def history
    @source_key = source.key
    @listened_tracks = params[:tipo] == "music"
    activities = current_profile.media_activities.includes(media_item: :media_collection)
    @entries = if @listened_tracks
      activities.listened.order(Arel.sql("last_listened_at DESC"), id: :desc).to_a
    else
      activities.played.order(played_at: :desc, id: :desc).to_a
    end
  end

  private

  def browse_filter
    CatalogBrowseFilter.new(tab: params[:tipo], query: params[:q], folder: params[:carpeta],
      category: params[:categoria], order: params[:orden], view: params[:vista], folders: library_folders)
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
      @concert_sections = concerts.sections(@concert_view)
      @recommended_entries = browse_recommendations(catalog, tab: @browse_filter.tab, concerts: concerts.concerts)
      render :concerts
    end
  end

  def browse_recommendations(catalog, tab:, concerts: [])
    recommendations = current_profile.catalog_recommendations.find_by(source_key: source.key)
    if !recommendations&.fresh? && source.configured? && current_profile.media_activities.played.where(media_item_id: catalog.items.select(:id)).exists?
      RefreshCatalogRecommendationsJob.perform_later
    end

    recommendations&.entries_for(tab, items: catalog.items, collections: catalog.collections, concerts: concerts) || []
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
