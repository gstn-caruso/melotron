require "digest"

class ConcertCatalog
  VIEWS = %w[artist year].freeze
  TITLE_SEPARATOR = /\s+[-–—]\s+/
  PART_SUFFIX = /[\s._\[(\-]+(?:dvd|cd|disco|disc|parte|part)[\s._-]*(\d{1,3})[\])]?\z/i
  NUMBERED_CLIP = /\A(\d{1,4})[ ._-]+/
  TRACK_ARTIST = /\A\d{1,4}\s+[-–—]\s+(.+?)\s+[-–—]\s+/
  DATE = /\b(\d{1,4})[.\/_-](\d{1,2})[.\/_-](\d{1,4})\b/
  VERSION_MARKER = /[\[(](?:audio (?:de )?consola|completo|sin marcas)[\])]|\s+[-–—]\s+restauraci[oó]n\b.*/i

  Recording = Data.define(:video, :stem, :folder) do
    def part_number
      MediaText.without_year(stem)[PART_SUFFIX, 1]&.to_i
    end

    def concert_title
      MediaText.without_year(MediaText.without_year(stem).sub(PART_SUFFIX, "")).squish
    end

    def year
      video.year || MediaText.year(stem) || MediaText.year(folder)
    end

    def date
      match = DATE.match(stem)
      return unless match

      first, month, last = match.captures.map(&:to_i)
      year, day = first >= 1800 ? [first, last] : [last, first]
      Date.new(year, month, day) if (1800..2099).cover?(year) && Date.valid_date?(year, month, day)
    end

    def venue
      _, event = stem.split(TITLE_SEPARATOR, 2)
      return unless event

      event = event.gsub(VERSION_MARKER, " ").gsub(DATE, " ").gsub(/\b(?:18|19|20)\d{2}\b/, " ")
      MediaText.normalize(event).sub(/\Aestadio /, "").presence
    end

    def order
      return [0, part_number, video.relative_path] if part_number && folder.nil?
      return [3, 0, video.relative_path] if video.relative_path.split("/")[1...-1].any? { |name| name.match?(/\bextras\b/i) }

      number = stem[NUMBERED_CLIP, 1]&.to_i
      [number ? 1 : 2, number || 0, video.relative_path]
    end
  end

  Concert = Data.define(:identity, :title, :artist, :year, :recordings, :known_video_ids) do
    def display_year
      year
    end

    def catalog_countries
      recordings.flat_map { |recording| recording.video.catalog_countries }
    end

    def catalog_details
      details = recordings.map { |recording| recording.video.catalog_details[:credits] }
      credits = CatalogMetadata::CREDIT_GROUPS.to_h do |group|
        [group, details.flat_map { |entry| entry[group] }]
      end
      credits["artist"] += [{ "name" => artist }] if artist.present?
      { credits: credits }
    end

    def first_video
      recordings.first.video
    end

    def artwork
      recordings.find { |recording| recording.video.artwork_path.present? }&.video || first_video
    end

    def video_ids
      recordings.map { |recording| recording.video.id }
    end
  end

  attr_reader :concerts

  def self.category?(name)
    MediaText.normalize(name) == "recitales"
  end

  def initialize(items:)
    # Scans retain unavailable rows; their grouping information preserves old recital identities and links.
    videos = items.unscope(where: :available).where(kind: "video")
    categories = videos.distinct.pluck(:category).select { |name| self.class.category?(name) }
    recordings = videos.where(category: categories).order(:relative_path).map do |video|
      path = video.relative_path.split("/")
      stem = File.basename(path.last, ".*")
      folders = path[0...-1]
      folders.pop while folders.size > 2 && folders.last.match?(/\A(?:extras|(?:dvd|cd|disco|disc|parte|part)[\s._-]*\d+\b.*)\z/i)
      Recording.new(video: video, stem: stem, folder: (folders.join("/") if folders.size > 1))
    end

    @concerts = recordings.group_by { |recording| recording.video.source_key }.flat_map do |source_key, source_recordings|
      @artists = source_recordings.filter_map do |recording|
        recording.video.artist&.squish&.presence || (split_artist(recording.concert_title) unless recording.folder)
      end.uniq { |artist| artist_key(artist) }.sort_by { |artist| -artist.length }
      group_recordings(source_recordings).filter_map do |key, group|
        build_concert(source_key, key, group)
      end
    end
    @concerts = reserve_legacy_keys(@concerts)
  end

  def sections(view, facets: nil)
    by_year = view == "year"
    entries = facets ? @concerts.select { |concert| facets.include?(concert) } : @concerts
    groups = entries.group_by { |concert| by_year ? concert.year : artist_key(concert.artist) }
    keys = groups.keys.compact.sort
    keys.reverse! if by_year
    keys << nil if groups.key?(nil)

    keys.map do |key|
      concerts = groups.fetch(key).sort_by { |concert| [-concert.year.to_i, MediaText.normalize(concert.title), concert.identity] }
      label = by_year ? key : concerts.first.artist
      [label || I18n.t(by_year ? "catalog.unknown_year" : "catalog.unknown_artist"), concerts]
    end
  end

  def find(reference)
    canonical_find(reference) ||
      @concerts.find { |concert| concert.known_video_ids.any? { |id| id.to_s == reference.to_s } } ||
      resolve_legacy_key(reference)
  end

  def canonical_find(reference)
    @concerts.find { |concert| concert.identity == reference.to_s }
  end

  private

  # An alias reserves its old URL. A newly indexed recording at that old path
  # needs its own canonical key, not the alias of an unrelated recording.
  def reserve_legacy_keys(concerts)
    sources = concerts.map { |concert| concert.first_video.source_key }.uniq
    reservations = ConcertKeyAlias.where(source_key: sources)
      .pluck(:source_key, :legacy_key, :media_item_id).to_h { |source, key, id| [[source, key], id] }
    return concerts if reservations.empty?

    occupied = concerts.map(&:identity).to_set
    concerts.map do |concert|
      source = concert.first_video.source_key
      reserved_id = reservations[[source, concert.identity]]
      next concert unless reserved_id && !concert.known_video_ids.include?(reserved_id)

      anchor = concert.known_video_ids.min
      ordinal = 0
      loop do
        candidate = "concert-#{Digest::SHA256.hexdigest([source, "reserved-legacy-key", concert.identity, anchor, ordinal].to_json)}"
        reservation = reservations[[source, candidate]]
        unless occupied.include?(candidate) || (reservation && !concert.known_video_ids.include?(reservation))
          occupied << candidate
          break concert.with(identity: candidate)
        end
        ordinal += 1
      end
    end
  end

  def resolve_legacy_key(reference)
    return unless ConcertKeyAlias::KEY.match?(reference.to_s)

    sources = @concerts.map { |concert| concert.first_video.source_key }.uniq
    matches = ConcertKeyAlias.where(source_key: sources, legacy_key: reference).filter_map do |entry|
      concert = canonical_find(entry.canonical_key)
      concert if concert && concert.first_video.source_key == entry.source_key &&
        concert.known_video_ids.include?(entry.media_item_id)
    end
    matches.first if matches.one?
  end

  def group_recordings(recordings)
    nested, loose = recordings.partition(&:folder)
    folders = nested.group_by(&:folder)
    parts, single_files = loose.partition(&:part_number)
    sets = parts.group_by { |recording| [recording.video.category, MediaText.normalize(recording.concert_title), recording.year] }
    sets_by_prefix = sets.values.group_by { |set| folder_prefix(set.first) }

    separate_sets = sets.filter_map do |key, set|
      recording = set.first
      exact_title = MediaText.normalize(recording.concert_title)
      prefix = folder_prefix(recording)
      matches = folders.keys.select do |folder|
        next false unless folder.start_with?("#{recording.video.category}/")

        folder_year = MediaText.year(File.basename(folder))
        next false if folder_year && recording.year && folder_year != recording.year

        title = MediaText.normalize(MediaText.without_year(File.basename(folder)))
        title == exact_title || (title == prefix && sets_by_prefix.fetch(prefix).one?)
      end
      next [[:parts, *key], set] unless matches.one?

      folders.fetch(matches.first).concat(set)
      nil
    end

    folders.map { |folder, group| [[:folder, folder], group] } + separate_sets + group_standalone(single_files)
  end

  def group_standalone(recordings)
    dates_by_venue = Hash.new { |venues, key| venues[key] = [] }
    shows = recordings.map do |recording|
      artist = artist_key(artist_for(recording))
      date = recording.date
      venue = recording.venue
      venue_key = [artist, date&.year || recording.year, venue] if artist && venue
      dates_by_venue[venue_key] << date if venue_key && date
      [recording, artist, date, venue_key]
    end

    shows.group_by do |recording, artist, date, venue_key|
      dates = dates_by_venue.fetch(venue_key, []).uniq
      date ||= dates.first if dates.one?
      artist && date ? [:dated, artist, date.iso8601] : [:recording, recording.video.relative_path]
    end.map do |key, group|
      [key, group.map(&:first)]
    end
  end

  def folder_prefix(recording)
    MediaText.normalize(recording.concert_title.split(TITLE_SEPARATOR, 2).first)
  end

  def build_concert(source_key, key, recordings)
    ordered = recordings.sort_by(&:order)
    available = ordered.select { |recording| recording.video.available? }
    return if available.empty?

    first = ordered.first
    folder = recordings.filter_map(&:folder).first
    title = if first.part_number && first.folder.nil?
      first.concert_title
    elsif folder
      MediaText.without_year(File.basename(folder))
    else
      MediaText.without_year(first.video.title)
    end

    artist = ordered.filter_map { |recording| recording.video.artist&.squish&.presence }.tally.max_by(&:last)&.first
    artist ||= folder_artist(ordered, folder) if folder
    artist ||= artist_for(first)
    identity = "concert-#{Digest::SHA256.hexdigest([source_key, *key].to_json)}"
    Concert.new(identity: identity, title: title.presence || first.video.title, artist: artist,
      year: ordered.filter_map(&:year).first, recordings: available, known_video_ids: ordered.map { |recording| recording.video.id })
  end

  def folder_artist(recordings, folder)
    parent_folders = File.dirname(folder).split("/").drop(1)
    return parent_folders.last if parent_folders.any?

    credits = recordings.filter_map { |recording| recording.stem[TRACK_ARTIST, 1] }
    name, count = credits.tally.max_by(&:last)
    return name if count && count * 2 > credits.size

    artist_from_title(File.basename(folder))
  end

  def artist_for(recording)
    recording.video.artist&.squish&.presence || artist_from_title(recording.concert_title) || artist_from_title(recording.video.title)
  end

  def artist_from_title(title)
    title = title.sub(/\Ashow de\s+/i, "")
    key = artist_key(title)
    return unless key

    @artists.find { |artist| key == artist_key(artist) || key.start_with?("#{artist_key(artist)} ") } || split_artist(title)
  end

  def split_artist(title)
    artist, event = title.split(/\s+(?:[-–—]|en|ante|live at|live in)\s+/i, 2)
    artist = artist&.sub(/\Ashow de\s+/i, "")
    artist.squish.presence if event.present?
  end

  def artist_key(artist)
    MediaText.normalize(artist.to_s.unicode_normalize).presence
  end
end
