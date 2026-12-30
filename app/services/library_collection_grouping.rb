class LibraryCollectionGrouping
  DISC = /\A(?:cd|disc|disco)\s*(\d+)\z/i

  def self.disc_number(name)
    name.to_s[DISC, 1]&.to_i
  end

  def initialize(root, sidecars:, declared_series_members: {})
    @root = root
    @sidecars = sidecars
    @collections = {}
    @declared_series_members = declared_series_members
  end

  def collections
    @collections.values
  end

  def collection_for(parts, category, kind)
    case kind
    when "track"
      return if parts.size < 3

      directory_parts = parts[0...-1]
      directory_parts.pop if directory_parts.size > 2 && self.class.disc_number(directory_parts.last)
      album = directory_parts.last
      artist = directory_parts[1] if directory_parts.size >= 3
      collection_for_path(directory_parts, category, "album", album, artist)
    when "episode"
      return if parts.size < 3

      declared_root = @declared_series_members[File.join(*parts)]
      directory_parts = declared_root ? declared_root.split("/") : parts.first(2)
      collection_for_path(directory_parts, category, "series", directory_parts.last, nil)
    end
  end

  private

  def collection_for_path(parts, category, kind, label, artist)
    path = File.join(*parts)
    @collections[path] ||= begin
      directory = File.join(@root, path)
      info = @sidecars.metadata(directory, kind == "album" ? "album.nfo" : "tvshow.nfo")
      year = MediaText.year(info[:year]) || MediaText.year(label)
      title = info[:title].presence || MediaText.without_year(label).sub(/\A(?:19|20)\d{2}\s+-\s+/, "")
      artist = info[:artist].presence || artist
      artwork_stems = %w[poster cover folder front fanart]
      artwork_stems.unshift("#{label}-poster") if kind == "series"
      { relative_path: path, kind: kind, category: category, title: title,
        search_text: MediaText.normalize([title, info[:original_title], artist, year, category].join(" ")),
        artist: artist, artist_key: ArtistCredit.new(artist).key, original_title: info[:original_title], imdb_id: info[:imdb_id], imdb_rating: info[:imdb_rating],
        year: year, description: info[:description],
        nfo_metadata: info[:catalog_metadata] || {},
        artwork_path: @sidecars.artwork(directory, artwork_stems) }
    end
  end
end
