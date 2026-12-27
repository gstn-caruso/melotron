class CatalogController < ApplicationController
  def index
    @source_configured = source.configured?
    catalog = HomeCatalog.new(items: items, collections: collections)
    return render_home_category(catalog) if params.key?(:categoria)

    @featured = catalog.featured
    return unless @featured

    @home_categories = catalog.editorial_categories
    @home_folders = catalog.folder_categories
    screen_items = items.where(kind: %w[movie episode])
    return unless screen_items.exists? || @featured.kind == "series"

    @continue = current_profile.media_activities.where(media_item_id: screen_items.select(:id), completed: false)
      .where("position > 0").includes(media_item: :media_collection).order(played_at: :desc, id: :desc).limit(8)
    @picks = Recommendations.new(current_profile, screen_items.includes(:media_collection)).picks
      .map(&:series_or_self).uniq
    @weekly_shelves = WeeklyCuration.new(current_profile, source).shelves
  end

  def browse
    @browse_filter = CatalogBrowseFilter.new(tab: params[:tipo], query: params[:q], folder: params[:carpeta],
      category: params[:categoria], order: params[:orden], view: params[:vista], folders: library_folders)
    return head :not_found unless @browse_filter.valid?

    @tab = @browse_filter.tab
    @query = @browse_filter.query
    @folder = @browse_filter.folder
    @category = @browse_filter.category
    @browse_favorites = favorite_catalog if @browse_filter.favorites?
    return browse_concerts if @browse_filter.concerts?

    navigate_catalog(folder: @folder, tab: @tab, search: @query.present?, browsing: true)
    @recommended_entries = browse_recommendations if @browse_favorites

    @genres = browse_genres if @query.blank?
    @categories = @genres ? @genres.choices : folder_choices
    if @genres && @category
      @category = @categories.find { |genre| MediaText.normalize(genre) == MediaText.normalize(@category) }
    end
    @title = @browse_filter.title
    if @browse_filter.music?
      browse_music
    else
      browse_titles
      sort_by_score if CatalogScores::ORDERS.include?(@sort)
    end
    @audio_formats = AudioFormats.for_entries(@sections.flat_map(&:second), items: items)
  end

  def artist
    @artist = music_catalog.artist(params[:nombre])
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
    @entries = @collection.available_items
    progress = current_profile.media_activities.where(media_item_id: @entries.select(:id))
    progress = progress.with_listen_totals if @collection.kind == "album"
    @progress = progress.index_by(&:media_item_id)
    if @collection.kind == "album"
      @tab = "music"
      @entries = @entries.includes(:file_metadata).to_a
      @audio_durations = MediaProbe.new(source).audio_durations(@entries)
      load_catalog_details(@collection)
    else
      @tab = "series"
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

  def items
    return super unless @folder

    super.where(category: @folder).where("instr(relative_path, '/') > 0")
  end

  def collections
    @folder ? super.where(category: @folder) : super
  end

  def browse_titles
    @sort_orders = @browse_filter.sort_orders
    @sort = @browse_filter.sort

    @sections = browse_sections.map do |label, scope|
      if @category
        scope = @genres ? @genres.filter(scope, @category) : scope.where(category: @category)
      end
      scope = scope.matching(@query) if @query.present?
      scope = scope.order(year: :desc) if @sort == "year"
      [t(label), scope.order(:title, :id).to_a]
    end
  end

  def browse_music
    @music_view = @browse_filter.music_view
    @music_views = @browse_filter.music_views
    music = music_catalog.listing(@music_view)
    @sections = music.sections
    @music_plays = music.played_at
  end

  def browse_concerts
    @concert_view = @browse_filter.concert_view
    @category = @browse_filter.concert_category
    scope = @category ? items.where(category: @category) : items
    catalog = ConcertCatalog.new(items: scope)
    if params.key?(:recital)
      @concert = catalog.find(params[:recital])
      return head :not_found unless @concert

      navigate_catalog(folder: @folder || @concert.first_video.category, tab: @tab, browsing: true)
      render :concert
    else
      navigate_catalog(folder: @folder || @category, tab: @tab, browsing: true)
      @concert_sections = catalog.sections(@concert_view)
      @recommended_entries = browse_recommendations(concerts: catalog.concerts)
      render :concerts
    end
  end

  def browse_recommendations(concerts: [])
    recommendations = current_profile.catalog_recommendations.find_by(source_key: source.key)
    if !recommendations&.fresh? && source.configured? && current_profile.media_activities.played.where(media_item_id: items.select(:id)).exists?
      RefreshCatalogRecommendationsJob.perform_later
    end

    recommendations&.entries_for(@tab, items: items, collections: collections, concerts: concerts) || []
  end

  def music_catalog
    MusicCatalog.new(items: items, collections: collections, activities: current_profile.media_activities,
      genres: @genres, genre: @category)
  end

  def sort_by_score
    @scores = CatalogScores.for(@sections.flat_map(&:second), @sort)
    @sections = @sections.map do |label, entries|
      ordered = entries.sort_by.with_index do |entry, index|
        score = @scores[entry]
        [score ? -score : Float::INFINITY, index]
      end
      [label, ordered]
    end
  end

  def render_home_category(catalog)
    @home_category = catalog.category(params[:categoria])
    return head :not_found unless @home_category

    navigate_catalog(folder: @home_category.title) if @home_category.key.to_s.start_with?("carpeta-")
    @entries = @home_category.entries
    @audio_formats = AudioFormats.for_entries(@entries, items: items)
    render :home_category
  end

  def browse_genres
    case @tab
    when "movies"
      CatalogGenres.new(items: items.where(kind: "movie"))
    when "series"
      CatalogGenres.new(items: items.where(kind: "episode"), collections: collections.where(kind: "series"))
    when "music"
      CatalogGenres.new(items: items.where(kind: "track"), collections: collections.where(kind: "album"), music: true)
    end
  end

  def folder_choices
    return [] unless @tab == "videos"

    items.where(kind: "video").distinct.order(:category).pluck(:category)
  end

  def browse_sections
    if @query.present?
      return [["catalog.titles", items.where(kind: %w[movie video])], ["catalog.collections", collections],
        ["catalog.tracks_and_episodes", items.where(kind: %w[track episode]).includes(:media_collection)]]
    end

    case @tab
    when "movies"
      sections = [["ui.movies", items.where(kind: "movie")]]
      sections << ["ui.videos", items.where(kind: "video")] if @folder
      sections
    when "series"
      sections = [["ui.series", collections.where(kind: "series")],
        ["catalog.loose_episodes", items.where(kind: "episode", media_collection_id: nil)]]
      sections << ["ui.videos", items.where(kind: "video")] if @folder
      sections
    when "videos" then [["ui.videos", items.where(kind: "video")]]
    else
      [["ui.movies", items.where(kind: "movie")], ["ui.series", collections.where(kind: "series")],
        ["catalog.loose_episodes", items.where(kind: "episode", media_collection_id: nil)],
        ["catalog.albums", collections.where(kind: "album")],
        ["catalog.loose_tracks", items.where(kind: "track", media_collection_id: nil)],
        ["ui.videos", items.where(kind: "video")]]
    end
  end
end
