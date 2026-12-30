class MusicPlaylistsController < ApplicationController
  before_action :load_playlist, only: [:show, :edit, :update, :destroy, :cover, :export]
  before_action -> { navigate_catalog(tab: "music", browsing: true) }, except: [:cover, :export]
  before_action :load_favorite_selection, only: :show

  def index
    @music_playlists = playlists.select(:id, :title).order(:title, :id)
  end

  def new
    @playlist = playlists.build
  end

  def create
    @playlist = playlists.build(playlist_params)
    save_playlist(:new)
  end

  def show
    @entries = @playlist.entries.includes(media_item: [:file_metadata, :media_collection]).to_a
    tracks = @entries.map(&:media_item).select { |track| track.audio? && track.available? && track.source_key == source.key }.uniq
    @progress = current_profile.media_activities.with_listen_totals.where(media_item_id: tracks.map(&:id)).index_by(&:media_item_id)
    @durations = MediaProbe.new(source).audio_durations(tracks, cached_only: true)
  end

  def edit
    prepare_edit
  end

  def update
    @playlist.assign_attributes(playlist_params)
    save_playlist(:edit)
  end

  def destroy
    @playlist.destroy!
    redirect_to music_playlists_path, status: :see_other
  end

  def cover
    return head :not_found unless @playlist.cover_data.present?

    send_data @playlist.cover_data, type: "image/webp", disposition: "inline"
  end

  def export
    text = MusicPlaylistFile.write(@playlist.entries.includes(:media_item), source: source)
    filename = @playlist.title.parameterize.presence || "playlist-#{@playlist.id}"
    send_data text, type: "audio/x-mpegurl; charset=utf-8", filename: "#{filename}.m3u8"
  rescue MusicPlaylistFile::Invalid
    redirect_to music_playlist_path(@playlist), alert: t("playlists.invalid_export"), status: :see_other
  end

  def import
    result = MusicPlaylistFile.new(tracks: items.where(kind: "track")).read(params[:playlist_file])
    if result.tracks.empty?
      return redirect_to music_playlists_path, alert: import_message(result), status: :see_other
    end

    playlist = playlists.transaction do
      created = playlists.create!(title: params[:title])
      created.append_items(result.tracks)
      created
    end
    redirect_to music_playlist_path(playlist), notice: import_message(result), status: :see_other
  rescue MusicPlaylistFile::Invalid, Playlist::LimitExceeded
    redirect_to music_playlists_path, alert: t("playlists.invalid_import"), status: :see_other
  rescue ActiveRecord::RecordInvalid => error
    redirect_to music_playlists_path, alert: error.record.errors.full_messages.to_sentence, status: :see_other
  end

  private

  def playlists
    current_profile.playlists.in_source(source)
  end

  def load_playlist
    @playlist = playlists.find(params[:id])
  end

  def playlist_params
    params.require(:music_playlist).permit(:title)
  end

  def save_playlist(template)
    cover = params.dig(:music_playlist, :cover)
    if cover.present?
      @playlist.cover_data = MusicPlaylistCover.read(cover)
    elsif params.dig(:music_playlist, :remove_cover) == "1"
      @playlist.cover_data = nil
    end
    if @playlist.save
      redirect_to edit_music_playlist_path(@playlist), notice: t("playlists.saved"), status: :see_other
    else
      render_editor(template)
    end
  rescue MusicPlaylistCover::Invalid
    @playlist.errors.add(:base, t("playlists.invalid_cover"))
    render_editor(template)
  end

  def render_editor(template)
    prepare_edit if template == :edit
    render template, status: :unprocessable_content
  end

  def prepare_edit
    @entries = @playlist.entries.includes(media_item: :media_collection)
    @query = params[:q].to_s.strip.first(120)
    candidates = items.where(kind: "track")
    if @query.present?
      albums = collections.where(kind: "album").matching(@query).select(:id)
      candidates = candidates.matching(@query).or(candidates.where(media_collection_id: albums))
    end
    @candidates = candidates.includes(:media_collection).order_display_title.limit(60)
  end

  def import_message(result)
    message = t("playlists.imported", count: result.tracks.size)
    return message if result.skipped_lines.empty?

    message + " " + t("playlists.skipped", count: result.skipped_lines.size,
      lines: result.skipped_lines.first(12).join(", "), suffix: ("…" if result.skipped_lines.size > 12))
  end
end
