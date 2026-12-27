class VideoPlaybackScreen
  attr_reader :tracks, :audio_tracks, :selected_subtitle, :episodes, :next_item

  def initialize(item, files:, activity:, favorites:)
    @tracks = files.subtitle_tracks.map { |track, label| [track, label, files.subtitle_preference_key(track)] }
    @audio_tracks = MediaPlayback.new(item, files).audio_tracks
    @selected_subtitle = activity&.subtitle_track
    @episodes = item.collection_members.select(:id, :season, :episode, :title).to_a if item.kind == "episode"
    unless favorites.active?
      ids = episodes ? episodes.map(&:id) : item.collection_members.ids
      @next_item = PlaybackQueue.new(ids).next_after(item)
    end
  end
end
