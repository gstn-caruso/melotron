require "nokogiri"
require "securerandom"

class LibraryScan
  class Busy < StandardError; end

  VIDEO = %w[.mp4 .m4v .mkv .webm .avi .mov .mpg .mpeg .ts .m2ts .wmv .ogv .flv].freeze
  AUDIO = %w[.mp3 .flac .m4a .aac .ogg .opus .wav .aiff .ape .wma .alac .mka].freeze
  ART = %w[.jpg .jpeg .png .webp].freeze
  SUBTITLES = %w[.vtt .srt].freeze
  ANIME = %w[anime animes].freeze
  SERIES = (%w[series television tv] + ANIME).freeze
  VIDEO_CATEGORIES = %w[documental documentales recitales charlas].freeze
  MOVIE_YEARS = /[ ._(-]((?:18|19|20)\d{2})(?=[ ._)\[-]|\z)/
  EPISODE = /s(\d{1,3})[ ._-]*e(\d{1,4})|\b(\d{1,3})x(\d{1,4})\b/i
  SEASON = /\A(?:season|temporada|s)\s*(\d+)\b/i
  DISC = /\A(?:cd|disc|disco)\s*(\d+)\z/i
  BATCH_SIZE = 300

  def initialize(source = MediaSource.new)
    @source = source
    @source_key = source.key
  end

  def call
    root = @source.root
    File.open(Rails.root.join("storage", "library-scan.lock"), "w") do |lock|
      raise Busy, I18n.t("messages.source_scan_busy") unless lock.flock(File::LOCK_EX | File::LOCK_NB)

      @root = root
      @scan_token = SecureRandom.hex
      @directories = {}
      @folders = []
      @metadata = {}
      @collections = {}
      @rows = []

      walk(root)
      persist
      Rails.cache.clear
      @rows.size
    end
  rescue SystemCallError => error
    Rails.logger.warn("Error al leer la biblioteca: #{error.class}")
    raise MediaSource::Unavailable, I18n.t("messages.source_scan_interrupted")
  end

  private

  def walk(directory)
    children(directory).each do |name|
      next if name.start_with?(".")

      path = File.join(directory, name)
      stat = File.lstat(path)
      if stat.directory?
        @folders << name if directory == @root
        walk(path)
      elsif stat.file?
        scan_file(path, stat)
      end
    end
  end

  def children(directory)
    @directories[directory] ||= Dir.children(directory).sort
  end

  def scan_file(path, stat)
    extension = File.extname(path).downcase
    return unless VIDEO.include?(extension) || AUDIO.include?(extension)

    relative_path = relative(path)
    parts = relative_path.split("/")
    stem = File.basename(path, File.extname(path))
    category = parts.size > 1 ? parts.first : "Sin categoría"
    kind = kind_for(extension, category, stem, parts[0...-1])
    metadata_names = ["#{stem}.nfo"]
    metadata_names << "movie.nfo" unless kind == "episode"
    info = metadata(File.dirname(path), *metadata_names)
    collection = collection_for(parts, category, kind)
    season, episode = episode_numbers(parts, stem) if kind == "episode"
    title, year = title_and_year(parts, stem, kind, info, episode)
    if kind == "track"
      track = stem[/\A(?:\d+-)?(\d{1,3})[ ._-]+/, 1]&.to_i
      disc = (parts[-2].to_s[DISC, 1] || stem[/\A(\d+)-\d{1,3}[ ._-]+/, 1])&.to_i
    end
    artist = info[:artist].presence || collection&.fetch(:artist)
    subtitle_paths = subtitles_for(path, stem) unless kind == "track"
    cover_names = kind == "movie" ? ["poster", stem] : [stem, "poster"]
    artwork_stems = ["#{stem}-poster", *cover_names, "cover", "folder", "fanart"]

    attributes = standard_fields.merge(relative_path: relative_path, kind: kind,
      category: category, title: title, original_title: info[:original_title], artist: artist, year: year,
      search_text: MediaText.normalize([title, info[:original_title], collection&.fetch(:title), artist, year, category, *info[:genres]].join(" ")),
      season: season, episode: episode, disc: disc, track: track,
      description: kind == "movie" ? info[:unlabeled_description] : info[:description],
      localized_descriptions: kind == "movie" ? info[:localized_descriptions] || {} : {}, genres: info[:genres] || [],
      nfo_metadata: info[:catalog_metadata] || {},
      imdb_id: info[:imdb_id] || ImdbItems.id_from(kind == "episode" ? stem : relative_path), tmdb_id: info[:tmdb_id],
      imdb_rating: info[:imdb_rating],
      artwork_path: artwork(File.dirname(path), artwork_stems),
      subtitles: subtitle_paths || [], byte_size: stat.size, file_modified_at: stat.mtime)
    @rows << [collection&.fetch(:relative_path), attributes]
  end

  def standard_fields
    { source_key: @source_key, scan_token: @scan_token, available: true }
  end

  def persist
    MediaItem.transaction(requires_new: true) do
      collection_ids = @collections.values.each_slice(BATCH_SIZE).flat_map do |batch|
        MediaCollection.upsert_all(batch, unique_by: [:source_key, :relative_path], returning: [:relative_path, :id]).rows
      end.to_h

      @rows.each_slice(BATCH_SIZE) do |batch|
        items = batch.map do |collection_path, attributes|
          attributes.merge(media_collection_id: collection_path && collection_ids.fetch(collection_path))
        end
        MediaItem.upsert_all(items, unique_by: [:source_key, :relative_path])
      end

      MediaItem.where(source_key: @source_key, available: true).where.not(scan_token: @scan_token).update_all(available: false)
      MediaCollection.where(source_key: @source_key, available: true).where.not(scan_token: @scan_token).update_all(available: false)
      LibraryIndex.upsert({ source_key: @source_key, folders: @folders, scan_token: @scan_token }, unique_by: :source_key)
    end
  end

  def relative(path)
    path.delete_prefix("#{@root.chomp("/")}/")
  end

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

  def collection_for(parts, category, kind)
    case kind
    when "track"
      return if parts.size < 3

      directory_parts = parts[0...-1]
      directory_parts.pop if directory_parts.size > 2 && directory_parts.last.match?(DISC)
      album = directory_parts.last
      artist = directory_parts[1] if directory_parts.size >= 3
      collection_for_path(directory_parts, category, "album", album, artist)
    when "episode"
      return if parts.size < 3

      directory_parts = parts.first(2)
      collection_for_path(directory_parts, category, "series", directory_parts.last, nil)
    end
  end

  def collection_for_path(parts, category, kind, label, artist)
    path = File.join(*parts)
    @collections[path] ||= begin
      directory = File.join(@root, path)
      info = metadata(directory, kind == "album" ? "album.nfo" : "tvshow.nfo")
      year = MediaText.year(info[:year]) || MediaText.year(label)
      title = info[:title].presence || MediaText.without_year(label).sub(/\A(?:19|20)\d{2}\s+-\s+/, "")
      artist = info[:artist].presence || artist
      artwork_stems = %w[poster cover folder front fanart]
      artwork_stems.unshift("#{label}-poster") if kind == "series"
      standard_fields.merge(relative_path: path, kind: kind, category: category, title: title,
        search_text: MediaText.normalize([title, info[:original_title], artist, year, category].join(" ")),
        artist: artist, original_title: info[:original_title], imdb_id: info[:imdb_id], imdb_rating: info[:imdb_rating],
        year: year, description: info[:description],
        nfo_metadata: info[:catalog_metadata] || {},
        artwork_path: artwork(directory, artwork_stems))
    end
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

  def metadata(directory, *names)
    name = names.find { |candidate| children(directory).include?(candidate) }
    return {} unless name

    path = File.join(directory, name)
    @metadata[path] ||= parse_metadata(path)
  end

  def parse_metadata(path)
    return {} unless File.lstat(path).file? && File.size(path) <= 256.kilobytes

    xml = Nokogiri::XML(File.read(path)) { |config| config.nonet }
    node = xml.root
    return {} unless node

    descriptions = node.xpath("./plot | ./synopsis | ./review | ./outline")
    {
      title: node.at_xpath("./title")&.text&.strip,
      original_title: node.at_xpath("./originaltitle")&.text&.strip,
      artist: node.at_xpath("./artist")&.text&.strip,
      year: node.at_xpath("./year | ./premiered")&.text&.strip,
      description: descriptions.first&.text&.strip,
      genres: node.xpath("./genre").map { |genre| genre.text.strip }.reject(&:empty?),
      catalog_metadata: catalog_metadata(node),
      imdb_id: ImdbItems.id_from(node.at_xpath('./uniqueid[@type="imdb"] | ./imdbid | ./id')&.text),
      tmdb_id: node.at_xpath('./uniqueid[@type="tmdb"] | ./tmdbid')&.text.to_i.nonzero?,
      imdb_rating: ImdbItems.community_rating(node.at_xpath('./ratings/rating[@name="imdb"]/value')&.text)
    }.merge(description_languages(descriptions))
  rescue Nokogiri::XML::SyntaxError
    {}
  end

  def catalog_metadata(node)
    credits = CatalogMetadata::CREDIT_GROUPS.to_h do |group|
      people = node.xpath("./#{group}").filter_map do |credit|
        name = (credit.at_xpath("./name") || credit).text.squish.presence
        role = credit.at_xpath("./role")&.text&.squish&.presence
        { "name" => name, "role" => role }.compact if name
      end
      [group, people]
    end
    credits["cast"] += node.xpath("./actor").filter_map do |actor|
      name = actor.at_xpath("./name")&.text&.squish&.presence
      role = actor.at_xpath("./role")&.text&.squish&.presence
      { "name" => name, "role" => role }.compact if name
    end
    { "tags" => node.xpath("./tag").map { |tag| tag.text.squish }.reject(&:empty?),
      "genres" => node.xpath("./genre").map { |genre| genre.text.squish }.reject(&:empty?),
      "credits" => credits.reject { |_, people| people.empty? } }
  end

  def description_languages(descriptions)
    translations = {}
    unlabeled = nil
    descriptions.each do |node|
      text = node.text.strip.presence
      next unless text

      language = node.lang.presence || node["lang"].presence
      if language
        code = language.downcase.split(/[-_]/).first
        translations[code] ||= text
      else
        unlabeled ||= text
      end
    end
    { localized_descriptions: translations, unlabeled_description: unlabeled }
  end

  def artwork(directory, stems)
    files = children(directory)
    name = stems.flat_map { |stem| ART.map { |extension| "#{stem.downcase}#{extension}" } }
      .filter_map { |candidate| files.find { |file| file.downcase == candidate } }.first
    relative(File.join(directory, name)) if name
  end

  def subtitles_for(path, stem)
    directory = File.dirname(path)
    children(directory).filter_map do |name|
      ext = File.extname(name).downcase
      next unless SUBTITLES.include?(ext)
      next unless name.start_with?("#{stem}.") || name == "#{stem}#{ext}"

      relative(File.join(directory, name))
    end
  end
end
