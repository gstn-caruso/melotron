class MediaController < ApplicationController
  MAX_CACHED_FILE_BYTES = 1.megabyte
  CACHE_TTL = 5.minutes

  before_action :load_media, except: :collection_art

  def show
    @entry = current_profile.media_activities.find_by(media_item: @item)
    @playing = params[:reproducir] == "1"
    load_favorites_playback if @playing
    @tab ||= catalog_section
    if @playing
      if @item.audio?
        @album = @item.media_collection unless @favorites_playback
        if @album
          @tab = "music"
          @audio_tracks = ordered_collection.includes(:file_metadata).to_a.presence || [@item]
          @audio_durations = MediaProbe.new(source).audio_durations(@audio_tracks)
          @audio_progress = current_profile.media_activities.with_listen_totals
            .where(media_item_id: @audio_tracks.map(&:id)).index_by(&:media_item_id)
          load_catalog_details(@album)
        else
          load_catalog_details(@item) unless @favorites_playback
        end
      else
        if @item.kind == "video" && params[:de_recital] == "1" && ConcertCatalog.category?(@item.category)
          @concert_return = browse_path(tipo: "concerts", vista: params[:vista], categoria: params[:categoria], recital: @item.id,
            anchor: helpers.dom_id(@item, "recording"))
        end
        @tracks = @files.subtitle_tracks.map { |track, label| [track, label, @files.subtitle_preference_key(track)] }
        @video_audio_tracks = MediaPlayback.new(@item, @files).audio_tracks
        @selected_subtitle = @entry&.subtitle_track
        @video_episodes = ordered_collection.select(:id, :season, :episode, :title).to_a if @item.kind == "episode"
      end
    end
    navigate_catalog(folder: @item.category, tab: @tab)
    @next_item = next_in_collection unless @item.audio? || @favorites_playback
    if !@playing && MediaItem::SCREEN_KINDS.include?(@item.kind)
      load_discussion(@item)
      load_external_scores(@item)
    end
    if !@playing && @item.audio?
      album = @item.media_collection
      album = nil unless album&.available? && album.source_key == @item.source_key
      load_catalog_details(album || @item)
      @catalog_credit_heading = t("metadata.album_credits") if album
    elsif !@playing && @item.kind == "movie"
      load_catalog_details(@item)
    end
  end

  def art
    return serve_poster(@item) if params[:poster] == "1"

    file = @files.artwork(backdrop: params[:fondo] == "1")
    file ? serve_file(file) : head(:not_found)
  end

  def collection_art
    collection = collections.find(params[:id])
    return serve_poster(collection) if params[:poster] == "1"

    if collection.artwork_path.present? && params[:fondo] != "1"
      return serve_file(source.file(collection.artwork_path), entry: collection)
    end

    item = collection.representative
    file = MediaFiles.new(item, source).artwork(backdrop: params[:fondo] == "1") if item
    file ? serve_file(file, entry: collection) : head(:not_found)
  end

  def stream
    serve_file(@files.original, type: @files.stream_type)
  end

  def playback
    track = params[:pista]
    unless track.nil? || (track.is_a?(String) && track.match?(/\A[0-9]{1,10}\z/))
      return render json: playback_description(track)
    end

    payload = nil
    cached = fetch_media_cache(@item, "playback", request.script_name, track || "default") do
      description = playback_description(track)
      payload = description.to_json
      payload if @files.metadata.present? && (track.nil? || description[:variants].any?)
    end
    render json: cached || payload
  end

  def adapted_stream
    playback = MediaPlayback.new(@item, @files)
    variant = playback.variants(params[:pista]).find { |candidate| candidate.name == params[:variant] && candidate.name != "original" }
    return head :not_found unless variant

    start = Float(params[:inicio], exception: false)
    start = 0 unless start&.finite? && start.positive?
    duration = playback.duration
    start = [start, [duration - 0.1, 0].max].min if duration
    start = playback.start_position(variant, start)
    response.headers["Content-Type"] = variant.mime
    response.headers["Cache-Control"] = "private, no-store"
    response.headers["X-Accel-Buffering"] = "no"
    response.headers["X-Media-Start"] = start.to_s
    self.response_body = playback.stream(variant, start)
  end

  def subtitle
    file = @files.subtitle(params[:track])
    file ? serve_file(file, type: "text/vtt; charset=utf-8") : head(:not_found)
  rescue MediaFiles::ConversionError
    head :unprocessable_content
  end

  def subtitle_preference
    return head :unprocessable_content if @item.audio?

    selection = params[:track]
    available = selection == "off" || @files.subtitle_tracks.any? do |track, _|
      @files.subtitle_preference_key(track) == selection
    end
    return head :unprocessable_content unless available

    entry = current_profile.media_activities.find_or_create_by!(media_item: @item)
    entry.update!(subtitle_track: selection)
    head :no_content
  end

  def prepare
    # A player opened before direct streaming may still call these endpoints.
    if request.format.json?
      status
    else
      redirect_to media_item_path(@item, reproducir: 1), status: :see_other
    end
  end

  def status
    @files.original
    payload = { status: "ready" }
    return render json: payload unless request.get?

    render json: fetch_media_cache(@item, "status") { payload.to_json }
  end

  def activity
    position = bounded_time(:position)
    duration = bounded_time(:duration)
    completed = params[:completed] == true || (duration > 0 && position / duration >= 0.96)
    if position.zero? && !completed
      entry = current_profile.media_activities.played.find_by(media_item: @item)
      return head :no_content unless entry
    end

    playback_id = params[:playback_id].to_s[/\A[0-9a-f]{32}\z/]
    listened = @item.audio? && completed
    entry ||= current_profile.media_activities.create_or_find_by!(media_item: @item)
    entry.with_lock do
      now = Time.current
      entry.record_listen(playback_id) if listened
      entry.completed_at ||= now if completed
      entry.update!(position: duration.positive? ? position.clamp(0, duration) : position,
        duration: duration, completed: completed, played_at: now)
    end

    if listened && playback_id
      count = entry.track_listens.count
      render json: { listen_count: count, listen_label: t("player.listen_count", count: count) }
    else
      head :no_content
    end
  end

  private

  def playback_description(track)
    playback = MediaPlayback.new(@item, @files)
    variants = playback.variants(track).map do |variant|
      direct = variant.name == "original"
      url = direct ? media_stream_path(@item) : media_adapted_stream_path(@item, variant.name, pista: track)
      { type: variant.content_type, url: url, direct: direct }
    end
    { duration: playback.duration, variants: variants }
  end

  def catalog_section
    case @item.kind
    when "movie" then "movies"
    when "episode" then "series"
    when "track" then "music"
    when "video" then ConcertCatalog.category?(@item.category) ? "concerts" : "browse"
    else "browse"
    end
  end

  def load_favorites_playback
    @favorites_tab = params[:lista].presence_in(FavoriteCatalog::KINDS.keys)
    return unless params[:lista] == "1" || @favorites_tab

    @tab = @favorites_tab || "browse"
    @favorites_playback = true
    @favorites_folder = params[:carpeta].presence_in(library_folders) if @favorites_tab
    @favorites_return = @favorites_tab ? browse_path(tipo: @favorites_tab, carpeta: @favorites_folder, anchor: "browse-favorites-title") : favorites_path
    catalog = if @favorites_folder
      FavoriteCatalog.new(profile: current_profile, source: source, items: items.where(category: @favorites_folder),
        collections: collections.where(category: @favorites_folder))
    else
      favorite_catalog
    end
    playlist = catalog.playback_ids(@favorites_tab)
    index = playlist.index(@item.id)
    @next_favorite = playlist[index + 1] if index
  end

  def serve_poster(entry)
    file = CommercialPosters.path(entry) if %w[movie series].include?(entry.kind)
    file ? serve_file(file, entry: entry) : head(:not_found)
  end

  def load_media
    @item = items.find(params[:id])
    @files = MediaFiles.new(@item, source)
  end

  def serve_file(path, type: nil, entry: @item)
    headers = { "accept-ranges" => "bytes", "cache-control" => "no-store", "x-content-type-options" => "nosniff" }
    headers["content-type"] = type if type
    status, file_headers, body = Rack::Files.new(nil, headers).serving(Rack::Request.new(request.env), path.to_s)
    self.status = status
    response.headers.merge!(file_headers)
    self.response_body = cached_file_body(entry, path, status, file_headers, body)
  end

  def cached_file_body(entry, path, status, headers, body)
    length = headers["content-length"].to_i
    range = headers["content-range"]
    return body unless request.get? && length.between?(1, MAX_CACHED_FILE_BYTES)
    return body unless status == 200 || (status == 206 && range)

    file = File.stat(path)
    content = nil
    cached = fetch_media_cache(entry, "file", path.to_s, file.dev, file.ino, file.size, file.mtime.to_r, file.ctime.to_r, range) do
      content = +"".b
      body.each { |chunk| content << chunk }
      content if content.bytesize == length
    end
    [cached || content]
  end

  def fetch_media_cache(entry, *parts, &block)
    # The scan token also invalidates entries in processes other than the scanner.
    key = ["media", entry.source_key, entry.scan_token, entry.class.table_name, entry.id, *parts]
    Rails.cache.fetch(key, expires_in: CACHE_TTL, skip_nil: true, &block)
  end

  def bounded_time(key)
    value = Float(params[key], exception: false)
    value&.finite? ? value.clamp(0, 30.days.to_i) : 0
  end

  def next_in_collection
    ordered = @video_episodes ? @video_episodes.map(&:id) : ordered_collection.ids
    index = ordered.index(@item.id)
    ordered[index + 1] if index
  end

  def ordered_collection
    return items.none unless @item.media_collection_id

    items.where(media_collection_id: @item.media_collection_id).in_playback_order
  end
end
