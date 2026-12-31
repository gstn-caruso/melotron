class MediaController < ApplicationController
  before_action :load_media, except: :collection_art
  before_action :load_favorite_selection, only: :show
  rescue_from MediaSource::Unavailable, with: :record_source_failure

  def show
    if request.path_parameters[:id] && @item.kind == "movie" && @item.movie_slug.present?
      path = movie_path(@item.movie_slug)
      path += "?#{request.query_string}" if request.query_string.present?
      return redirect_to(path, allow_other_host: false)
    end

    @entry = current_profile.media_activities.find_by(media_item: @item)
    @playing = params[:reproducir] == "1"
    @saga_navigation = SagaNavigation.for_item(@item, params, hidden_ids: movie_preferences.hidden_ids)
    @tab = catalog_section
    @playing ? prepare_playback_screen : prepare_detail_screen
    navigate_catalog(folder: @item.category, tab: @tab, saga_navigation: @saga_navigation)
  end

  def art
    return serve_cover_only if params[:cover_only] == "1"

    if params[:extra_thumbnail] == "1" || params[:video_preview] == "1"
      return head(:not_found) unless MediaItem::VIDEO_KINDS.include?(@item.kind)

      extra = params[:extra_thumbnail] == "1" || ExtraVideo.new(@item).extra?
      path = VideoPreviewArtwork.new(@item, source: source, extra: extra).path
      return path ? serve_file(path) : head(:not_found)
    end

    if params[:thumbnail] == "1"
      return head :not_found unless @item.kind == "episode"

      thumbnail = VideoPreviewArtwork.new(@item, source: source, extra: ExtraVideo.new(@item).extra?).path
      return thumbnail ? serve_file(thumbnail) : head(:not_found)
    end

    manual = ManualArtwork.path(@item)
    return serve_file(manual, type: "image/webp") if manual

    if params[:poster] == "1" && MediaItem::VIDEO_KINDS.include?(@item.kind)
      path = VideoPreviewArtwork.new(@item, source: source, extra: ExtraVideo.new(@item).extra?).path
      return path ? serve_file(path) : head(:not_found)
    end

    return serve_poster(@item) if params[:poster] == "1"

    file = if params[:cache] == "1"
      if params[:fondo] == "1"
        @files.cached_backdrop
      elsif @item.artwork_path.present?
        source.file(@item.artwork_path)
      else
        @files.cached_artwork
      end
    else
      @files.artwork(backdrop: params[:fondo] == "1")
    end
    file ? serve_file(file) : head(:not_found)
  end

  def collection_art
    collection = collections.find(params[:id])
    return serve_cover_only(collection) if params[:cover_only] == "1"
    manual = ManualArtwork.path(collection)
    return serve_file(manual, type: "image/webp", entry: collection) if manual

    if collection.artwork_path.present? && params[:fondo] != "1"
      return serve_file(source.file(collection.artwork_path), entry: collection)
    end

    return serve_poster(collection) if params[:poster] == "1"

    return head :not_found if params[:cache] == "1" && params[:fondo] == "1"

    item = collection.representative
    file = if item
      files = MediaFiles.new(item, source)
      if params[:cache] == "1"
        files.cached_artwork
      else
        files.artwork(backdrop: params[:fondo] == "1")
      end
    end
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
    cached = MediaReadCache.new(@item).fetch("playback", request.script_name, track || "default") do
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

    render json: MediaReadCache.new(@item).fetch("status") { payload.to_json }
  end

  def activity
    # A late report must never update a different active profile. Legacy
    # progress clients without an identity remain supported, but consumption
    # and any explicit identity must match the authenticated session.
    if params.key?(:playback_profile_id) || params.key?(:playback_consumption) || params.key?(:playback_coverage)
      return head :forbidden unless params[:playback_profile_id].to_s == current_profile.id.to_s
    end

    stamp = PlaybackProgressStamp.parse(params[:progress_session], params[:progress_sequence])
    return head :unprocessable_content if !stamp && (params.key?(:progress_session) || params.key?(:progress_sequence))

    revision = params.fetch(:progress_revision, 0).to_s
    return head :unprocessable_content unless revision.match?(/\A\d+\z/)
    revision = Integer(revision, 10)

    consumption = if params.key?(:playback_consumption)
      ConsumptionObservation.parse(params[:playback_consumption]) || (return head :unprocessable_content)
    end

    report = if params.key?(:playback_coverage)
      parsed = PlaybackReport.parse(params[:playback_coverage])
      return head :unprocessable_content unless parsed&.consistent_with?(consumption)

      parsed
    end

    result = MediaActivity.record_progress(profile: current_profile, media_item: @item,
      position: Float(params[:position], exception: false),
      duration: Float(params[:duration], exception: false),
      completed: params[:completed] == true,
      playback_id: params[:playback_id].to_s[/\A[0-9a-f]{32}\z/], stamp: stamp, revision: revision, consumption: consumption, report: report)

    if result.listen_count
      count = result.listen_count
      render json: { listen_count: count, listen_label: t("player.listen_count", count: count) }
    else
      head :no_content
    end
  end

  private

  def record_source_failure(error)
    if @item && (%w[stream playback adapted_stream prepare status].include?(action_name) || (action_name == "show" && @playing))
      LibraryAuditObservation.record_playback_failure(@item, revision: MediaFileRevision.of(@item))
    end
    render plain: error.message, status: :not_found
  end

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

  def prepare_playback_screen
    @favorites = FavoritePlayback.new(item: @item, profile: current_profile, source: source, items: visible_items,
      collections: collections, folders: library_folders, requested_tab: params[:lista], requested_folder: params[:carpeta])
    @tab = @favorites.tab || "browse" if @favorites.active?
    if @item.audio?
      @audio_screen = AudioPlaybackScreen.new(@item, profile: current_profile, source: source, favorites: @favorites)
      load_catalog_details(@audio_screen.catalog_entry) if @audio_screen.catalog_entry
    else
      @video_screen = VideoPlaybackScreen.new(@item, files: @files, activity: @entry, favorites: @favorites, hidden_ids: movie_preferences.hidden_ids)
      @series_playback_context = SeriesPlaybackContext.for(@item, params, hidden_ids: movie_preferences.hidden_ids) unless @saga_navigation || @favorites.active?
      if @item.kind == "video" && params[:de_recital] == "1" && ConcertCatalog.category?(@item.category)
        @concert_return = browse_path(tipo: "concerts", vista: params[:vista], categoria: params[:categoria], recital: @item.id,
          anchor: helpers.dom_id(@item, "recording"))
      end
    end
  end

  def prepare_detail_screen
    @series_playback_context = SeriesPlaybackContext.for(@item, params, hidden_ids: movie_preferences.hidden_ids) unless @saga_navigation
    @extra_detail = ExtraVideo.new(@item).extra?
    if MediaItem::SCREEN_KINDS.include?(@item.kind) || (@item.kind == "video" && @extra_detail)
      load_discussion(@item)
      load_external_scores(@item)
    end
    if @item.audio?
      album = @item.album
      album = nil unless album&.available? && album.source_key == @item.source_key
      load_catalog_details(album || @item)
      @catalog_credit_heading = t("metadata.album_credits") if album
    elsif @item.kind == "movie"
      load_catalog_details(@item)
    else
      load_research_recommendations(@item)
    end
  end

  def serve_cover_only(entry = @item)
    visible = if entry.is_a?(CatalogGroup)
      collections.where(kind: "series", id: entry.id).exists?
    else
      visible_items.where(kind: "movie", id: entry.id).exists?
    end
    return head(:not_found) unless visible

    file = CatalogCoverArtwork.new(entry, source: source).path
    file ? serve_file(file, entry: entry) : head(:not_found)
  rescue Errno::ENOENT
    head(:not_found)
  end

  def serve_poster(entry)
    file = CommercialPosters.path(entry) if %w[movie series].include?(entry.kind)
    file ||= CachedWorkArtwork.new(entry, source: source).path
    file ? serve_file(file, entry: entry) : head(:not_found)
  end

  def load_media
    @item = if action_name == "show" && request.path_parameters[:slug]
      slug = request.path_parameters.fetch(:slug)
      raise ActiveRecord::RecordNotFound unless MovieSlug.valid?(slug)

      items.where(kind: "movie").find_by!(movie_slug: slug)
    else
      items.find(params[:id])
    end
    @files = MediaFiles.new(@item, source)
  end

  def serve_file(path, type: nil, entry: @item)
    status, headers, body = MediaHttpDelivery.new(request: request, cache: MediaReadCache.new(entry)).serve(path, type: type)
    self.status = status
    response.headers.merge!(headers)
    self.response_body = body
  end
end
