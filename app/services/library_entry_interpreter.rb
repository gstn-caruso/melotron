class LibraryEntryInterpreter
  VIDEO = %w[.mp4 .m4v .mkv .webm .avi .mov .mpg .mpeg .ts .m2ts .wmv .ogv .flv].freeze
  AUDIO = %w[.mp3 .flac .m4a .aac .ogg .opus .wav .aiff .ape .wma .alac .mka].freeze
  ANIME = %w[anime animes].freeze
  SERIES = (%w[series television tv] + ANIME).freeze
  VIDEO_CATEGORIES = %w[documental documentales recitales charlas].freeze
  MOVIE_YEARS = /[ ._(-]((?:18|19|20)\d{2})(?=[ ._)\[-]|\z)/
  EPISODE = /s(\d{1,3})[ ._-]*e(\d{1,4})|\b(\d{1,3})x(\d{1,4})\b/i
  SEASON = /\A(?:season|temporada|s)\s*(\d+)\b/i

  def initialize(tree, sidecars:, grouping:)
    @tree = tree
    @sidecars = sidecars
    @grouping = grouping
  end

  def interpret(path, stat)
    extension = File.extname(path).downcase
    return unless VIDEO.include?(extension) || AUDIO.include?(extension)

    relative_path = @tree.relative(path)
    parts = relative_path.split("/")
    stem = File.basename(path, File.extname(path))
    category = parts.size > 1 ? parts.first : "Sin categoría"
    kind = kind_for(extension, category, stem, parts[0...-1])
    metadata_names = ["#{stem}.nfo"]
    metadata_names << "movie.nfo" unless kind == "episode"
    info = @sidecars.metadata(File.dirname(path), *metadata_names)
    collection = @grouping.collection_for(parts, category, kind)
    season, episode = episode_numbers(parts, stem) if kind == "episode"
    title, year = title_and_year(parts, stem, kind, info, episode)
    if kind == "track"
      track = stem[/\A(?:\d+-)?(\d{1,3})[ ._-]+/, 1]&.to_i
      disc = LibraryCollectionGrouping.disc_number(parts[-2]) || stem[/\A(\d+)-\d{1,3}[ ._-]+/, 1]&.to_i
    end
    artist = info[:artist].presence || collection&.fetch(:artist)
    subtitle_paths = @sidecars.subtitles_for(path, stem) unless kind == "track"
    cover_names = kind == "movie" ? ["poster", stem] : [stem, "poster"]
    artwork_stems = ["#{stem}-poster", *cover_names, "cover", "folder", "fanart"]

    attributes = { relative_path: relative_path, kind: kind,
      category: category, title: title, original_title: info[:original_title], artist: artist, artist_key: ArtistCredit.new(artist).key, year: year,
      search_text: MediaText.normalize([title, info[:original_title], collection&.fetch(:title), artist, year, category, *info[:genres]].join(" ")),
      season: season, episode: episode, disc: disc, track: track,
      description: kind == "movie" ? info[:unlabeled_description] : info[:description],
      localized_descriptions: kind == "movie" ? info[:localized_descriptions] || {} : {}, genres: info[:genres] || [],
      nfo_metadata: info[:catalog_metadata] || {},
      imdb_id: info[:imdb_id] || ImdbItems.id_from(kind == "episode" ? stem : relative_path), tmdb_id: info[:tmdb_id],
      imdb_rating: info[:imdb_rating],
      artwork_path: @sidecars.artwork(File.dirname(path), artwork_stems),
      subtitles: subtitle_paths || [], byte_size: stat.size, file_modified_at: stat.mtime }
    LibrarySnapshot::Entry.new(collection_path: collection&.fetch(:relative_path), attributes: attributes)
  end

  private

  def kind_for(extension, category, stem, subfolders)
    return "track" if AUDIO.include?(extension)
    return "video" if subfolders.last.to_s.casecmp?("extras")

    category = MediaText.normalize(category)
    if ANIME.include?(category) && subfolders.any? { |folder| MediaText.normalize(folder) == "peliculas" }
      return "movie"
    end
    return "episode" if SERIES.include?(category) || stem.match?(EPISODE)
    return "video" if VIDEO_CATEGORIES.include?(category)

    "movie"
  end

  def title_and_year(parts, stem, kind, info, episode)
    if kind == "track"
      label = stem.sub(/\A(?:\d+-)?\d{1,3}[ ._-]+/, "")
    elsif kind == "episode"
      suffix = stem.match(EPISODE)&.post_match.to_s.sub(/\A[ ._-]+/, "")
      technical_suffix = suffix.match?(/\A(?:\[|\d{3,4}p|web[ ._-]|blu[ ._-]?ray|hdtv)/i)
      label = suffix.presence unless technical_suffix
      label ||= episode ? "Episodio #{episode}" : stem
    else
      folder = parts[-2] if parts.size >= 3
      folder = nil if kind == "movie" && MediaText.normalize(folder) == "peliculas"
      label = folder.presence || stem.tr(".", " ")
      label = label.split(MOVIE_YEARS).first.to_s.strip if folder.nil? && label.match?(MOVIE_YEARS)
    end

    year = MediaText.year(info[:year])
    year ||= MediaText.year(parts[-2]) || stem[MOVIE_YEARS, 1]&.to_i unless kind == "track"
    [info[:title].presence || MediaText.without_year(label).presence || stem, year]
  end

  def episode_numbers(parts, stem)
    match = stem.match(EPISODE)
    return [(match[1] || match[3]).to_i, (match[2] || match[4]).to_i] if match

    season = parts[2...-1].to_a.filter_map { |part| part[SEASON, 1] }.first
    number = stem[/\A(\d{1,4})[ ._-]/, 1] || stem[/\s-\s(\d{1,4})(?=\b|_)/, 1]
    [season&.to_i, number&.to_i]
  end
end
