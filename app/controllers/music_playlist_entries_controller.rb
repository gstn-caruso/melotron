class MusicPlaylistEntriesController < ApplicationController
  before_action :load_playlist

  def create
    track = items.where(kind: "track").find(params[:media_item_id])
    @playlist.append_tracks([track])
    return_to_editor
  rescue MusicPlaylist::LimitExceeded
    return_to_editor(alert: t("playlists.track_limit", count: MusicPlaylist::MAX_TRACKS))
  end

  def update
    direction = { "up" => -1, "down" => 1 }[params[:direction]]
    return head :unprocessable_content unless direction

    @playlist.move_entry(params[:id], direction)
    return_to_editor
  end

  def destroy
    @playlist.remove_entry(params[:id])
    return_to_editor
  end

  private

  def load_playlist
    @playlist = current_profile.music_playlists.in_source(source).find(params[:music_playlist_id])
  end

  def return_to_editor(**options)
    redirect_to edit_music_playlist_path(@playlist, q: params[:q].to_s.first(120).presence, anchor: "playlist-edit-tracks"),
      status: :see_other, **options
  end
end
