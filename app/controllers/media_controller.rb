class MediaController < ApplicationController
  before_action :load_media, except: :collection_art

  def show
    @entry = current_profile.media_activities.find_by(media_item: @item)
    @playing = params[:reproducir] == "1"
    if @playing
      if @item.audio?
        @album = @item.media_collection
        if @album
          @tab = "music"
          @audio_tracks = ordered_collection.includes(:file_metadata).to_a.presence || [@item]
          @audio_durations = MediaProbe.new(source).audio_durations(@audio_tracks)
          @audio_progress = current_profile.media_activities.where(media_item_id: @audio_tracks.map(&:id)).index_by(&:media_item_id)
        end
      else
        @tracks = @files.subtitle_tracks.map { |track, label| [track, label, @files.subtitle_preference_key(track)] }
        @selected_subtitle = @entry&.subtitle_track
        @video_episodes = ordered_collection.select(:id, :season, :episode, :title).to_a if @item.kind == "episode"
      end
    end
    @next_item = next_in_collection unless @item.audio?
    if !@playing && %w[movie episode].include?(@item.kind)
      @official_imdb = @item.official_imdb_match
      @imdb = ImdbItems.match(@item, current_profile.imdb_import, imdb_id: @official_imdb&.imdb_id)
      @imdb_id = @item.imdb_id || ImdbItems.id_from(@item.relative_path) || @official_imdb&.imdb_id || @imdb&.fetch("id")
      @film_sources = @item.external_film_sources if @item.kind == "movie"
    end
  end

  def art
    return serve_poster(@item) if params[:poster] == "1"

    file = @files.artwork(backdrop: params[:fondo] == "1")
    file ? serve_file(file, cache: "private, max-age=3600") : head(:not_found)
  end

  def collection_art
    collection = collections.find(params[:id])
    return serve_poster(collection) if params[:poster] == "1"

    if collection.artwork_path.present? && params[:fondo] != "1"
      return serve_file(source.file(collection.artwork_path), cache: "private, max-age=3600")
    end

    item = collection.representative
    file = MediaFiles.new(item, source).artwork(backdrop: params[:fondo] == "1") if item
    file ? serve_file(file, cache: "private, max-age=3600") : head(:not_found)
  end

  def stream
    serve_file(@files.original, type: @files.stream_type)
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
    render json: { status: "ready" }
  end

  def activity
    position = bounded_time(:position)
    duration = bounded_time(:duration)
    completed = params[:completed] == true || (duration > 0 && position / duration >= 0.96)
    if position.zero? && !completed
      entry = current_profile.media_activities.played.find_by(media_item: @item)
      return head :no_content unless entry
    end

    entry ||= current_profile.media_activities.create_or_find_by!(media_item: @item)
    entry.with_lock do
      now = Time.current
      entry.completed_at ||= now if completed
      entry.update!(position: duration.positive? ? position.clamp(0, duration) : position,
        duration: duration, completed: completed, played_at: now)
    end
    head :no_content
  end

  def favorite
    entry = current_profile.media_activities.create_or_find_by!(media_item: @item)
    entry.with_lock { entry.update!(favorite: !entry.favorite) }
    redirect_back fallback_location: media_item_path(@item)
  end

  private

  def serve_poster(entry)
    file = CommercialPosters.path(entry) if %w[movie series].include?(entry.kind)
    file ? serve_file(file, cache: "private, max-age=3600") : head(:not_found)
  end

  def load_media
    @item = items.find(params[:id])
    @files = MediaFiles.new(@item, source)
  end

  def serve_file(path, type: nil, cache: "no-store")
    headers = { "accept-ranges" => "bytes", "cache-control" => cache, "x-content-type-options" => "nosniff" }
    headers["content-type"] = type if type
    status, file_headers, body = Rack::Files.new(nil, headers).serving(Rack::Request.new(request.env), path.to_s)
    self.status = status
    response.headers.merge!(file_headers)
    self.response_body = body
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
