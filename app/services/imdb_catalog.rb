require "net/http"
require "tmpdir"
require "zlib"

class ImdbCatalog
  class Unavailable < StandardError; end

  DATA_HOST = "https://datasets.imdbws.com/".freeze
  BASICS = "title.basics.tsv.gz".freeze
  RATINGS = "title.ratings.tsv.gz".freeze
  FILM_TYPES = %w[movie tvMovie short tvSpecial video].freeze

  def initialize(source = MediaSource.new)
    @items = MediaItem.in_source(source).where(kind: "movie")
  end

  def refresh(directory: nil)
    return sync(directory) if directory.present?

    Dir.mktmpdir("melotron-imdb") do |folder|
      [BASICS, RATINGS].each { |filename| download(filename, folder) }
      sync(folder)
    end
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, Zlib::GzipFile::Error => error
    raise Unavailable, "No se pudo actualizar el catálogo de IMDb (#{error.class})."
  end

  private

  def sync(directory)
    films = @items.to_a
    indexed = Hash.new { |index, key| index[key] = [] }
    years = films.filter_map(&:year).map(&:to_s).to_set
    films.each do |film|
      next if film.year.nil? || film.imdb_id

      [film.title, film.original_title].compact.each do |title|
        indexed[[MediaText.normalize(title), film.year]] << film.id
      end
    end

    ids_by_film = Hash.new { |index, key| index[key] = Set.new }
    if indexed.present?
      Zlib::GzipReader.open(File.join(directory, BASICS), encoding: "UTF-8") do |file|
        file.gets
        file.each_line do |line|
          imdb_id, kind, title, original, _, year, = line.split("\t", 7)
          next unless FILM_TYPES.include?(kind) && years.include?(year)

          [title, original].uniq.each do |name|
            ids = indexed.fetch([MediaText.normalize(name), year.to_i], [])
            ids.each { |media_id| ids_by_film[media_id].add(imdb_id) }
          end
        end
      end
    end

    resolved = films.filter_map do |film|
      matches = ids_by_film[film.id]
      imdb_id = film.imdb_id || (matches.first if matches.one?)
      { media_item_id: film.id, media_identity: film.imdb_identity, imdb_id: imdb_id } if ImdbItems::ID.match?(imdb_id.to_s)
    end
    ratings = read_ratings(directory, resolved.pluck(:imdb_id).to_set)
    resolved.each { |row| row[:rating] = ratings[row[:imdb_id]] }
    ImdbTitleMatch.transaction do
      ImdbTitleMatch.where(media_item_id: @items.select(:id)).delete_all
      resolved.each_slice(200) { |rows| ImdbTitleMatch.insert_all!(rows) }
    end
    resolved.size
  end

  def read_ratings(directory, ids)
    Zlib::GzipReader.open(File.join(directory, RATINGS), encoding: "UTF-8") do |file|
      file.gets
      file.each_line.with_object({}) do |line, ratings|
        imdb_id, score, = line.split("\t", 3)
        ratings[imdb_id] = ImdbItems.community_rating(score) if ids.include?(imdb_id)
      end
    end
  end

  def download(filename, directory)
    uri = URI.join(DATA_HOST, filename)
    File.open(File.join(directory, filename), "wb") do |file|
      Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30) do |http|
        http.request(Net::HTTP::Get.new(uri)) do |response|
          raise Unavailable, "IMDb devolvió HTTP #{response.code} al descargar #{filename}." unless response.is_a?(Net::HTTPSuccess)

          response.read_body { |chunk| file.write(chunk) }
        end
      end
    end
  end
end
