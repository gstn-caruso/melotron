class CatalogController < ApplicationController
  PAGE_SIZE = 36
  TABS = {
    "movies" => "ui.movies", "series" => "ui.series", "music" => "ui.music", "videos" => "ui.videos"
  }.freeze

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
    @tab = TABS.key?(params[:tipo]) ? params[:tipo] : nil
    @query = params[:q].to_s.strip.first(120)
    @category = params[:categoria].presence
    @genres = browse_genres if @query.blank?
    @categories = @genres ? @genres.choices : folder_choices
    if @genres && @category
      @category = @categories.find { |genre| MediaText.normalize(genre) == MediaText.normalize(@category) }
    end
    @page = [params[:pagina].to_i, 1].max
    @title = t(@query.present? ? "catalog.search" : TABS.fetch(@tab, "ui.browse"))
    return browse_artists if @tab == "music" && @query.blank? && params[:vista] == "artist"

    @sort_orders = CatalogScores::ORDERS if @query.present? || !@tab.in?(%w[music videos])
    @sort_orders = ["year", *@sort_orders] if @tab.in?(%w[movies series])
    @sort = params[:orden] if @sort_orders&.include?(params[:orden])
    sort_by_scores = CatalogScores::ORDERS.include?(@sort)
    offset = @query.present? ? 0 : (@page - 1) * PAGE_SIZE

    @sections = browse_sections.map do |label, scope, type|
      if @category
        scope = @genres ? @genres.filter(scope, @category) : scope.where(category: @category)
      end
      scope = scope.matching(@query) if @query.present?
      scope = scope.order(year: :desc) if @sort == "year"
      scope = scope.order(:title, :id)
      entries = sort_by_scores ? scope.to_a : scope.offset(offset).limit(PAGE_SIZE + 1).to_a
      [t(label), entries, type]
    end
    sort_by_score(offset) if sort_by_scores
    @sections.map! do |label, entries, type|
      [label, entries.first(PAGE_SIZE), entries.size > PAGE_SIZE, type]
    end
  end

  def artist
    @artist = music_catalog.artist(params[:nombre])
    return head :not_found unless @artist

    @tab = "music"
    @audio_formats = AudioFormats.for_entries(@artist.albums + @artist.tracks, items: items)
    tracks = items.where(kind: "track", media_collection_id: @artist.albums.map(&:id))
    @album_tracks = tracks.in_playback_order.group_by(&:media_collection_id)
    @progress = current_profile.media_activities.where(media_item_id: tracks.select(:id)).index_by(&:media_item_id)
  end

  def collection
    @collection = collections.find(params[:id])
    @entries = items.where(media_collection: @collection).in_playback_order
    progress = current_profile.media_activities.where(media_item_id: @entries.select(:id))
    progress = progress.with_listen_totals if @collection.kind == "album"
    @progress = progress.index_by(&:media_item_id)
    if @collection.kind == "album"
      @tab = "music"
      @entries = @entries.includes(:file_metadata).to_a
      @audio_durations = MediaProbe.new(source).audio_durations(@entries)
    else
      @first = @entries.first
      load_discussion(@collection)
      load_external_scores(@collection)
    end
  end

  def favorites
    @entries = current_profile.media_activities.where(media_item_id: items.select(:id), favorite: true)
      .includes(:media_item).order(updated_at: :desc)
  end

  def history
    @source_key = source.key
    @listened_tracks = params[:tipo] == "music"
    if @listened_tracks
      @entries = current_profile.media_activities.listened.includes(media_item: :media_collection)
        .order(Arel.sql("last_listened_at DESC"), id: :desc).to_a
      return
    end

    history_scope = current_profile.media_activities.played
    @page = params[:pagina].to_s.to_i.clamp(1, [history_scope.count.ceildiv(PAGE_SIZE), 1].max)
    entries = history_scope.includes(media_item: :media_collection).order(played_at: :desc, id: :desc)
      .offset((@page - 1) * PAGE_SIZE).limit(PAGE_SIZE + 1).to_a
    @entries = entries.first(PAGE_SIZE)
    @more_entries = entries.size > PAGE_SIZE
  end

  private

  def browse_artists
    @music_view = "artist"
    @sections = music_catalog.artist_sections
    @audio_formats = AudioFormats.for_entries(@sections.flat_map(&:second), items: items)
  end

  def music_catalog
    MusicCatalog.new(items: items, collections: collections, genres: @genres, genre: @category)
  end

  def sort_by_score(offset)
    @scores = CatalogScores.for(@sections.flat_map(&:second), @sort)
    @sections.map! do |label, entries, type|
      ordered = entries.sort_by.with_index do |entry, index|
        score = @scores[entry]
        [score ? -score : Float::INFINITY, index]
      end
      [label, ordered.slice(offset, PAGE_SIZE + 1) || [], type]
    end
  end

  def render_home_category(catalog)
    @home_category = catalog.category(params[:categoria])
    return head :not_found unless @home_category

    @page_count = [@home_category.entries.size.ceildiv(PAGE_SIZE), 1].max
    @page = params[:pagina].to_s.to_i.clamp(1, @page_count)
    @entries = @home_category.entries.slice((@page - 1) * PAGE_SIZE, PAGE_SIZE)
    @more_entries = @page < @page_count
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
        ["catalog.tracks_and_episodes", items.where(kind: %w[track episode])]]
    end

    case @tab
    when "movies" then [["ui.movies", items.where(kind: "movie")]]
    when "series"
      [["ui.series", collections.where(kind: "series")], ["catalog.loose_episodes", items.where(kind: "episode", media_collection_id: nil)]]
    when "music"
      [["catalog.albums", collections.where(kind: "album")], ["catalog.loose_tracks", items.where(kind: "track", media_collection_id: nil)]]
    when "videos" then [["ui.videos", items.where(kind: "video")]]
    else
      [["ui.movies", items.where(kind: "movie"), "movies"], ["ui.series", collections.where(kind: "series"), "series"],
        ["catalog.loose_episodes", items.where(kind: "episode", media_collection_id: nil), "series"],
        ["catalog.albums", collections.where(kind: "album"), "music"],
        ["catalog.loose_tracks", items.where(kind: "track", media_collection_id: nil), "music"],
        ["ui.videos", items.where(kind: "video"), "videos"]]
    end
  end
end
