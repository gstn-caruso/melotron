class AudioFormats
  def self.for_entries(entries, items:)
    albums = entries.select { |entry| entry.kind == "album" }
    tracks = entries.select { |entry| entry.kind == "track" }
    tracks_by_album = items.where(kind: "track", media_collection_id: albums.map(&:id))
      .select(:media_collection_id, :relative_path).group_by(&:media_collection_id)

    album_formats = albums.index_with do |album|
      formats = tracks_by_album.fetch(album.id, []).filter_map { |track| label(track) }
      formats.uniq.sort.join(" / ").presence
    end
    album_formats.merge(tracks.index_with { |track| label(track) }).compact
  end

  def self.label(track)
    track.extension.delete_prefix(".").upcase.presence
  end

  private_class_method :label
end
