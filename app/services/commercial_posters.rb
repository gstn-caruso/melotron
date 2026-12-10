require "digest"
require "fileutils"
require "net/http"
require "open3"
require "tempfile"
require "uri"

class CommercialPosters
  CATALOG_HOST = "v3-cinemeta.strem.io"
  POSTER_HOST = "images.metahub.space"
  LIVE_POSTER_HOST = "live.metahub.space"
  IMAGE_EXTENSIONS = { "mjpeg" => ".jpg", "png" => ".png", "webp" => ".webp" }.freeze
  MAX_BYTES = 2.megabytes

  def self.path(entry)
    base = destination(entry)
    IMAGE_EXTENSIONS.each_value do |extension|
      path = "#{base}#{extension}"
      return path if File.file?(path)
    end
    nil
  end

  def self.destination(entry)
    identity = [entry.source_key, entry.relative_path, entry.kind, entry.title, entry.original_title, entry.year,
      entry.imdb_id, entry.artwork_path]
    Rails.root.join("storage", "posters", entry.source_key, Digest::SHA256.hexdigest(identity.to_json))
  end

  def initialize(source = MediaSource.new)
    @source = source
  end

  def import
    return 0 unless @source.configured?

    @provider_unavailable = false
    directory = Rails.root.join("storage", "posters", @source.key)
    FileUtils.mkdir_p(directory)
    File.open(directory.join("import.lock"), "a") do |lock|
      lock.flock(File::LOCK_EX)
      films = MediaItem.in_source(@source).where(kind: "movie").includes(:imdb_title_match)
      series = MediaCollection.in_source(@source).where(kind: "series")
      films.find_each.count { |film| import_entry(film, directory) } +
        series.find_each.count { |show| import_entry(show, directory) }
    end
  end

  private

  def import_entry(entry, directory)
    return false if self.class.path(entry)

    local_path = local_poster(entry)
    return true if local_path && store_poster(entry, directory) { |file| IO.copy_stream(local_path, file) }
    return false if @provider_unavailable

    id = ImdbItems.id_from(entry.imdb_id) || ImdbItems.id_from(entry.relative_path)
    return download_poster(entry, directory, id) if id

    matched_id = entry.official_imdb_match&.imdb_id if entry.is_a?(MediaItem)
    return true if matched_id && download_poster(entry, directory, matched_id)

    id = search(entry)
    id && id != matched_id && download_poster(entry, directory, id)
  rescue Timeout::Error, SocketError, EOFError, OpenSSL::SSL::SSLError, SystemCallError => error
    Rails.logger.warn("Importación de pósters: #{error.class}") unless @provider_unavailable
    false
  end

  def local_poster(entry)
    path = entry.artwork_path.to_s
    return unless File.basename(path, File.extname(path)).match?(/(?:\A|[-_. ])poster\z/i)

    @source.file(path)
  rescue MediaSource::Unavailable
    nil
  end

  def download_poster(entry, directory, id)
    return false unless ImdbItems::ID.match?(id.to_s)

    image_path = "/poster/medium/#{id}/img"
    status, image = get(POSTER_HOST, image_path)
    _, image = get(LIVE_POSTER_HOST, image_path) if status&.start_with?("3")
    image && store_poster(entry, directory) { |file| file.write(image) }
  end

  def store_poster(entry, directory)
    Tempfile.create("poster-", directory) do |file|
      file.binmode
      yield file
      file.flush
      extension = portrait_format(file.path)
      return false unless extension

      File.rename(file.path, "#{self.class.destination(entry)}#{extension}")
    end
    true
  end

  def portrait_format(path)
    probe, status = Open3.capture2("ffprobe", "-v", "quiet", "-protocol_whitelist", "file", "-select_streams", "v:0",
      "-show_entries", "stream=codec_name,width,height", "-of", "csv=p=0", path)
    codec, width, height = probe.strip.split(",")
    IMAGE_EXTENSIONS[codec] if status.success? && width.to_i.positive? && width.to_i < height.to_i
  end

  def search(entry)
    titles = [entry.title, entry.original_title].compact.flat_map do |title|
      [title, *title.sub(/\s+\([^()]*\z/, "").split(/\s+-\s+/)]
    end
    titles.uniq.each do |title|
      query = URI.encode_uri_component(title)
      _, body = get(CATALOG_HOST, "/catalog/#{entry.kind}/top/search=#{query}.json")
      next unless body

      matches = Array(JSON.parse(body)["metas"]).select do |candidate|
        candidate["type"] == entry.kind && ImdbItems::ID.match?(candidate["id"].to_s)
      end
      match = poster_match(matches, title, entry.year)
      return match.fetch("id") if match
    end
    nil
  rescue JSON::ParserError
    nil
  end

  def poster_match(matches, title, year)
    eligible = matches.select do |candidate|
      release_year = MediaText.year(candidate["releaseInfo"])
      year ? release_year == year : release_year && release_year <= Date.current.year
    end
    exact = eligible.select { |candidate| title_key(candidate["name"]) == title_key(title) }
    return exact.first if exact.one?
    return if exact.many?

    # Cinemeta searches translated titles but may return the title in English.
    eligible.first if eligible.one? && eligible.first == matches.first
  end

  def title_key(title)
    MediaText.normalize(title).sub(/\A(?:the|el|la|los|las) /, "").delete(" ")
  end

  def get(host, resource)
    return [nil, nil] if @provider_unavailable

    Net::HTTP.start(host, 443, use_ssl: true, open_timeout: 4, read_timeout: 6, max_retries: 0) do |http|
      http.request(Net::HTTP::Get.new(resource)) do |response|
        if response.code == "429"
          @provider_unavailable = true
          Rails.logger.warn("Importación de pósters: límite de consultas del proveedor")
        end
        return [response.code, nil] unless response.is_a?(Net::HTTPSuccess)

        body = "".b
        response.read_body do |chunk|
          return [response.code, nil] if body.bytesize + chunk.bytesize > MAX_BYTES

          body << chunk
        end
        return [response.code, body]
      end
    end
  rescue Timeout::Error, SocketError, EOFError, OpenSSL::SSL::SSLError, SystemCallError
    @provider_unavailable = true
    raise
  end
end
