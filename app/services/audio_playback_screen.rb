class AudioPlaybackScreen
  attr_reader :album_playback, :catalog_entry

  def initialize(item, profile:, source:, favorites:)
    return if favorites.active?

    album = item.media_collection
    @catalog_entry = album || item
    if album
      @album_playback = AlbumPlayback.new(album: album, profile: profile, source: source, selected_track: item)
    end
  end
end
