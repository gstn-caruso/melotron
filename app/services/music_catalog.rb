class MusicCatalog
  Listing = Data.define(:sections, :played_at)
  Artist = Data.define(:name, :albums, :tracks)

  def self.artist_key(name)
    name.to_s.squish.presence&.downcase(:fold)&.unicode_normalize
  end

  def initialize(items:, collections:, activities:, genres: nil, genre: nil)
    @tracks = items.where(kind: "track")
    @scopes = { album: collections.where(kind: "album"), track: @tracks.where(media_collection_id: nil) }
    @scopes.transform_values! { |scope| genres.filter(scope, genre) } if genre
    @activities = activities
  end

  def listing(view)
    return recent_listing if view == "recent"

    Listing.new(sections: grouped_sections(view), played_at: {})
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

  def grouped_sections(view)
    by_year = view == "year"
    entries = @scopes.values.flat_map { |scope| scope.order(:id).to_a }
    groups = entries.group_by do |entry|
      by_year ? entry.year : self.class.artist_key(entry.artist)
    end
    keys = groups.keys.compact
    keys = by_year ? keys.sort.reverse : keys.sort_by { |artist| [MediaText.normalize(artist), artist] }
    keys << nil if groups.key?(nil)

    keys.map do |key|
      group = groups.fetch(key)
      label = by_year ? key : group.first.artist&.squish&.presence
      label ||= I18n.t(by_year ? "catalog.unknown_year" : "catalog.unknown_artist")
      ordered = if by_year
        group.sort_by { |entry| title_order(entry) }
      else
        albums, tracks = group.partition { |entry| entry.kind == "album" }
        albums.sort_by { |album| album_order(album) } + tracks.sort_by { |track| title_order(track) }
      end
      [label, ordered]
    end
  end

  def album_order(album)
    [album.year || Float::INFINITY, *title_order(album)]
  end

  def title_order(entry)
    [MediaText.normalize(entry.title), entry.title, entry.kind, entry.id]
  end

  def recent_listing
    listens = @activities.played.joins(:media_item)
    album_tracks = @tracks.where(media_collection_id: @scopes.fetch(:album).select(:id))
    album_plays = listens.merge(album_tracks).group("media_items.media_collection_id").maximum(:played_at)
    track_plays = listens.merge(@scopes.fetch(:track)).group(:media_item_id).maximum(:played_at)

    played_at = { album: album_plays, track: track_plays }.each_with_object({}) do |(kind, plays), timestamps|
      @scopes.fetch(kind).where(id: plays.keys).each do |entry|
        timestamps[entry] = plays.fetch(entry.id)
      end
    end
    entries = played_at.keys.sort_by { |entry| [-played_at.fetch(entry).to_r, entry.kind, entry.id] }
    sections = entries.empty? ? [] : [[nil, entries]]
    Listing.new(sections: sections, played_at: played_at)
  end
end
