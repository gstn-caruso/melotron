class MusicCatalog
  Listing = Data.define(:sections, :played_at)
  Artist = Data.define(:name, :albums, :tracks, :album_tracks, :available_tracks, :progress) do
    def decades
      albums.group_by { |album| album.year ? album.year / 10 * 10 : nil }
    end

    def release_years
      (albums + tracks).filter_map(&:year).minmax.compact.uniq
    end

    def genres
      (albums + available_tracks).flat_map(&:catalog_genres)
        .uniq { |genre| MediaText.normalize(genre) }.first(4)
    end

    def top_tracks
      available_tracks.filter_map do |track|
        activity = progress[track.id]
        [track, activity] if activity&.listen_count.to_i.positive?
      end.sort_by { |track, activity| [-activity.listen_count, -activity.last_listened_at.to_r, track.id] }
        .first(5).map(&:first)
    end

    def suggested_tracks
      openers = albums.filter_map { |album| album_tracks[album.id]&.first }
      (openers | tracks | available_tracks).first(5)
    end
  end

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

    albums, tracks = @scopes.map do |kind, scope|
      ids = scope.where.not(artist: nil).pluck(:id, :artist).filter_map do |id, credit|
        id if self.class.artist_key(credit) == key
      end
      selected = scope.where(id: ids).order(:id)
      selected = selected.includes(:file_metadata) if kind == :track
      selected.to_a
    end
    first = albums.first || tracks.first
    return unless first

    albums.sort_by! { |album| album_order(album) }
    tracks.sort_by! { |track| title_order(track) }
    album_tracks = @tracks.where(media_collection_id: albums.map(&:id)).in_playback_order
      .includes(:file_metadata).group_by(&:media_collection_id)
    available_tracks = album_tracks.values.flatten + tracks
    progress = @activities.where(media_item_id: available_tracks.map(&:id)).with_listen_totals.index_by(&:media_item_id)

    Artist.new(name: first.artist.squish, albums: albums, tracks: tracks, album_tracks: album_tracks,
      available_tracks: available_tracks, progress: progress)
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
