class AlbumPlayback
  attr_reader :album, :tracks, :progress, :durations, :selected_track

  def initialize(album:, profile:, source:, selected_track: nil)
    @album = album
    @selected_track = selected_track
    members = selected_track ? selected_track.collection_members : album.available_items
    @tracks = members.includes(:file_metadata).to_a
    @tracks = [selected_track] if @tracks.empty? && selected_track
    @progress = profile.media_activities.with_listen_totals.where(media_item_id: tracks.map(&:id)).index_by(&:media_item_id)
    @durations = MediaProbe.new(source).audio_durations(tracks)
  end
end
