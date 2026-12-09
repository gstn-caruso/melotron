class CatalogController < ApplicationController
  PAGE_SIZE = 36
  TABS = {
    "movies" => "ui.movies", "series" => "ui.series", "music" => "ui.music", "videos" => "ui.videos"
  }.freeze

  def index
    @source_configured = source.configured?
    @media_count = items.count
    return if @media_count.zero?

    @featured = items.where(kind: "movie").where.not(artwork_path: nil).order(file_modified_at: :desc, id: :asc).first ||
      items.where(kind: %w[movie video]).order(file_modified_at: :desc, id: :asc).first ||
      collections.order(:title).first || items.first

    @continue = current_profile.media_activities.where(media_item_id: items.select(:id), completed: false)
      .where("position > 0").includes(:media_item).order(played_at: :desc).limit(8)
    @picks = Recommendations.new(current_profile, items).picks
    @weekly_shelves = WeeklyCuration.new(current_profile, source).shelves
    @films = items.where(kind: "movie").where.not(id: @featured.is_a?(MediaItem) ? @featured.id : nil)
      .order(Arel.sql("artwork_path IS NULL"), file_modified_at: :desc, id: :asc).limit(12)
    @series = collections.where(kind: "series").order(:title).limit(12)
    @albums = collections.where(kind: "album").order(Arel.sql("artwork_path IS NULL"), :artist, :title).limit(12)
    @videos = items.where(kind: "video").order(:category, file_modified_at: :desc, id: :asc).limit(12)
  end

  def browse
    @tab = TABS.key?(params[:tipo]) ? params[:tipo] : nil
    @tabs = TABS.transform_values { |label| t(label) }
    @query = params[:q].to_s.strip.first(120)
    @category = params[:categoria].presence
    @categories = category_choices
    @page = [params[:pagina].to_i, 1].max
    @title = t(@query.present? ? "catalog.search" : TABS.fetch(@tab, "ui.browse"))
    @sections = browse_sections.map do |label, scope, type|
      scope = scope.where(category: @category) if @category
      scope = scope.matching(@query) if @query.present?
      scope = scope.order(:title, :id)
      offset = @query.present? ? 0 : (@page - 1) * PAGE_SIZE
      results = scope.offset(offset).limit(PAGE_SIZE + 1).to_a
      [t(label), results.first(PAGE_SIZE), results.size > PAGE_SIZE, type]
    end
  end

  def collection
    @collection = collections.find(params[:id])
    @entries = items.where(media_collection: @collection).in_playback_order
    @first = @entries.first
    @progress = current_profile.media_activities.where(media_item_id: @entries.select(:id)).index_by(&:media_item_id)
  end

  def favorites
    @entries = current_profile.media_activities.where(media_item_id: items.select(:id), favorite: true)
      .includes(:media_item).order(updated_at: :desc)
  end

  def history
    history_scope = current_profile.media_activities.played
    @page = params[:pagina].to_s.to_i.clamp(1, [history_scope.count.ceildiv(PAGE_SIZE), 1].max)
    @source_key = source.key
    entries = history_scope.includes(media_item: :media_collection).order(played_at: :desc, id: :desc)
      .offset((@page - 1) * PAGE_SIZE).limit(PAGE_SIZE + 1).to_a
    @entries = entries.first(PAGE_SIZE)
    @more_entries = entries.size > PAGE_SIZE
  end

  private

  def category_choices
    case @tab
    when "movies" then items.where(kind: "movie").distinct.order(:category).pluck(:category)
    when "series" then items.where(kind: "episode").distinct.order(:category).pluck(:category)
    when "music" then items.where(kind: "track").distinct.order(:category).pluck(:category)
    when "videos" then items.where(kind: "video").distinct.order(:category).pluck(:category)
    else []
    end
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
        ["catalog.albums", collections.where(kind: "album"), "music"], ["ui.videos", items.where(kind: "video"), "videos"]]
    end
  end
end
