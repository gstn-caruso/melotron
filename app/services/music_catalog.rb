class MusicCatalog
  Artist = Data.define(:name, :albums, :tracks)

  def self.artist_key(name)
    name.to_s.squish.presence&.downcase(:fold)&.unicode_normalize
  end

  def initialize(items:, collections:, genres: nil, genre: nil)
    @scopes = {
      album: collections.where(kind: "album"),
      track: items.where(kind: "track", media_collection_id: nil)
    }
    @scopes.transform_values! { |scope| genres.filter(scope, genre) } if genre
  end

  def artist_sections
    entries = @scopes.values.flat_map { |scope| scope.order(:id).to_a }
    groups = entries.group_by { |entry| self.class.artist_key(entry.artist) }
    keys = groups.keys.compact.sort_by { |key| [MediaText.normalize(key), key] }
    keys << nil if groups.key?(nil)

    keys.map do |key|
      group = groups.fetch(key)
      label = group.first.artist&.squish&.presence || I18n.t("catalog.unknown_artist")
      albums, tracks = group.partition { |entry| entry.kind == "album" }
      ordered = albums.sort_by { |album| album_order(album) } + tracks.sort_by { |track| title_order(track) }
      [label, ordered]
    end
  end

  def artist(name)
    key = self.class.artist_key(name)
    return unless key

    albums, tracks = @scopes.values.map do |scope|
      ids = scope.where.not(artist: nil).pluck(:id, :artist).filter_map do |id, credit|
        id if self.class.artist_key(credit) == key
      end
      scope.where(id: ids).order(:id).to_a
    end
    first = albums.first || tracks.first
    return unless first

    Artist.new(name: first.artist.squish,
      albums: albums.sort_by { |album| album_order(album) },
      tracks: tracks.sort_by { |track| title_order(track) })
  end

  private

  def album_order(album)
    [album.year || Float::INFINITY, *title_order(album)]
  end

  def title_order(entry)
    [MediaText.normalize(entry.title), entry.title, entry.kind, entry.id]
  end
end
