class VideoPlaybackScreen
  attr_reader :tracks, :audio_tracks, :selected_subtitle, :episodes, :next_item

  def initialize(item, files:, activity:, favorites:, hidden_ids: Set.new)
    @tracks = files.subtitle_tracks.map { |track, label| [track, label, files.subtitle_preference_key(track)] }
    @audio_tracks = MediaPlayback.new(item, files).audio_tracks
    @selected_subtitle = activity&.subtitle_track
    visible_members = item.collection_members.where.not(id: hidden_ids.to_a)
    @episodes = visible_members.select(:id, :season, :episode, :title).to_a if item.kind == "episode"
    unless favorites.active?
      ids = episodes ? episodes.map(&:id) : visible_members.ids
      @next_item = PlaybackQueue.new(ids).next_after(item)
    end
  end
end
