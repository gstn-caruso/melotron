require "digest"
require "fileutils"
require "net/http"
require "open3"
require "tempfile"
require "uri"

class CommercialPosters
  CATALOG_HOST = CinemetaIdentityLookup::HOST
  POSTER_HOST = "images.metahub.space"
  LIVE_POSTER_HOST = "live.metahub.space"
  IMAGE_EXTENSIONS = { "mjpeg" => ".jpg", "png" => ".png", "webp" => ".webp" }.freeze
  MAX_BYTES = 2.megabytes

  def self.path(entry)
    base = destination(entry)
    # The extra association lookup is needed only for an entry that already
    # has a scoped-cache directory, not every ordinary catalogue card.
    verified = verified_imdb_id(entry) if File.directory?("#{base}-verified")
    bases = [(verified_destination(entry, verified) if verified), base].compact
    bases.each do |base|
      IMAGE_EXTENSIONS.each_value do |extension|
        path = "#{base}#{extension}"
        return path if File.file?(path)
      end
    end
    nil
  end

  def self.verified_imdb_id(entry)
    return unless %w[movie series].include?(entry.kind)

    id = entry.official_imdb_match&.imdb_id || entry.manually_confirmed_imdb_id
    id if ImdbItems::ID.match?(id.to_s) && entry.catalog_imdb_id == id
  end

  # Existing global cache files keep their legacy lookup. New scoped imports
  # additionally bind the filename to the exact currently verified IMDb ID.
  def self.verified_destination(entry, id)
    "#{destination(entry)}-verified/#{id}"
  end

  def self.destination(entry)
    identity = [entry.source_key, entry.relative_path, entry.kind, entry.title, entry.original_title, entry.year,
      entry.imdb_id, entry.artwork_path]
    manual_id = entry.manually_confirmed_imdb_id
    if manual_id
      identity << ["manual_imdb", manual_id]
    else
      rejected = entry.current_imdb_decisions.reject(&:confirmed?).map(&:imdb_id).sort
      identity << ["rejected_imdb", rejected] if rejected.any?
    end
    Rails.root.join("storage", "posters", entry.source_key, Digest::SHA256.hexdigest(identity.to_json))
  end

  def initialize(source = MediaSource.new)
    @source = source
  end

  def import
    with_import_directory do |directory|
      films = MediaItem.in_source(@source).where(kind: "movie").includes(:imdb_title_match, :imdb_match_decisions)
      series = Series.in_source(@source).includes(:imdb_match_decisions, :imdb_title_match)
      films.find_each.count { |film| import_entry(film, directory) } + series.find_each.count { |show| import_entry(show, directory) }
    end
  end

  # Scoped saga pilot: only current, verified identities. A mere name or
  # unverified local IMDb hint never leads to a remote lookup in this mode.
  def import_verified(entries)
    return 0 unless entries.is_a?(Array) && entries.size.between?(1, CatalogSagaCoverImport::MAX_SAGAS) &&
      entries.uniq.size == entries.size && entries.all? { |entry| eligible?(entry) }

    with_import_directory do |directory|
      entries.count do |entry|
        next false unless entry.reload_current_catalog_entry
        next false unless eligible?(entry)
        next false if CatalogSagaArtwork.new(entry).cover_route_params

        id = self.class.verified_imdb_id(entry)
        next false unless id

        import_entry(entry, directory, verified_id: id)
      rescue ActiveRecord::RecordNotFound
        false
      end
    end
  end

  private

  def with_import_directory
    return 0 unless @source.configured?

    @provider_unavailable = false
    directory = Rails.root.join("storage", "posters", @source.key)
    FileUtils.mkdir_p(directory)
    File.open(directory.join("import.lock"), "a") do |lock|
      lock.flock(File::LOCK_EX)
      yield directory
    end
  end

  def eligible?(entry)
    ((entry.is_a?(MediaItem) && entry.kind == "movie") || (entry.is_a?(CatalogGroup) && entry.kind == "series")) &&
      entry.source_key == @source.key && entry.available?
  end

  def import_entry(entry, directory, verified_id: nil)
    return false if self.class.path(entry)

    local_path = local_poster(entry)
    return true if local_path && store_poster(entry, directory) { |file| IO.copy_stream(local_path, file) }
    return false if @provider_unavailable

    id = verified_id || ImdbItems.id_from(entry.catalog_imdb_id)
    return download_poster(entry, directory, id, verified: verified_id.present?) if id
    return false unless entry.imdb_name_match_allowed?

    id = search(entry)
    id && download_poster(entry, directory, id)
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

  def download_poster(entry, directory, id, verified: false)
    return false unless ImdbItems::ID.match?(id.to_s)

    target = self.class.verified_destination(entry, id) if verified
    image_path = "/poster/medium/#{id}/img"
    status, image = get(POSTER_HOST, image_path)
    _, image = get(LIVE_POSTER_HOST, image_path) if status&.start_with?("3")
    image && store_poster(entry, directory, verified_id: (id if verified), target: target) { |file| file.write(image) }
  end

  def store_poster(entry, directory, verified_id: nil, target: nil)
    expected_destination = self.class.destination(entry)
    Tempfile.create("poster-", directory) do |file|
      file.binmode
      yield file
      file.flush
      extension = portrait_format(file.path)
      return false unless extension

      return false unless entry.reload_current_catalog_entry && self.class.destination(entry) == expected_destination
      if verified_id
        return false unless eligible?(entry) && self.class.verified_imdb_id(entry) == verified_id &&
          self.class.verified_destination(entry, verified_id) == target
        FileUtils.mkdir_p(File.dirname(target))
      end
      File.rename(file.path, "#{target || self.class.destination(entry)}#{extension}")
      PreparePosterPaletteJob.notify(entry)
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
    lookup = CinemetaIdentityLookup.new do |resource|
      _, body = get(CATALOG_HOST, resource)
      JSON.parse(body) if body
    end
    lookup.poster_id(entry)
  rescue JSON::ParserError
    nil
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
