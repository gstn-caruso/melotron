require "net/http"
require "tmpdir"
require "zlib"

class ImdbCatalog
  class Unavailable < StandardError; end

  DATA_HOST = "https://datasets.imdbws.com/".freeze
  BASICS = "title.basics.tsv.gz".freeze
  RATINGS = "title.ratings.tsv.gz".freeze
  EPISODES = "title.episode.tsv.gz".freeze
  TITLE_KINDS = {
    "movie" => "movie", "tvMovie" => "movie", "short" => "movie", "tvSpecial" => "movie", "video" => "movie",
    "tvSeries" => "series", "tvMiniSeries" => "series"
  }.freeze

  def initialize(source = MediaSource.new)
    @items = MediaItem.in_source(source).where(kind: MediaItem::SCREEN_KINDS)
    @series = MediaCollection.in_source(source).where(kind: "series")
  end

  def refresh(directory: nil)
    return sync(directory) if directory.present?

    Dir.mktmpdir("melotron-imdb") do |folder|
      files = [BASICS, RATINGS]
      files << EPISODES if @items.where(kind: "episode").where.not(media_collection_id: nil).exists?
      files.each { |filename| download(filename, folder) }
      sync(folder)
    end
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, Zlib::GzipFile::Error => error
    raise Unavailable, "No se pudo actualizar el catálogo de IMDb (#{error.class})."
  end

  private

  def sync(directory)
    movies = @items.where(kind: "movie").to_a
    episodes = @items.where(kind: "episode").includes(:media_collection).to_a
    series = @series.to_a
    title_ids = resolve_titles(movies + series, directory)
    title_ids.merge!(resolve_episodes(episodes, title_ids, directory))
    ratings = read_ratings(directory, title_ids.values.to_set)
    matches = title_ids.map do |title, imdb_id|
      { media_item_id: (title.id if title.is_a?(MediaItem)), media_collection_id: (title.id if title.is_a?(MediaCollection)),
        media_identity: title.imdb_identity, imdb_id: imdb_id, rating: ratings[imdb_id] }
    end

    ImdbTitleMatch.transaction do
      ImdbTitleMatch.where(media_item_id: @items.select(:id)).or(ImdbTitleMatch.where(media_collection_id: @series.select(:id))).delete_all
      matches.each_slice(200) { |rows| ImdbTitleMatch.insert_all!(rows) }
    end
    matches.size
  end

  def resolve_titles(titles, directory)
    ids = {}
    indexed = Hash.new { |index, key| index[key] = [] }
    titles.each do |title|
      explicit_id = title.local_imdb_id
      if ImdbItems::ID.match?(explicit_id.to_s)
        ids[title] = explicit_id
      elsif title.year || title.kind == "series"
        [title.title, title.original_title].compact.uniq.each do |name|
          indexed[[title.kind, MediaText.normalize(name), title.year&.to_s]] << title
        end
      end
    end
    ids.merge(unique_matches(title_candidates(indexed, directory)))
  end

  def title_candidates(indexed, directory)
    candidates = Hash.new { |matches, title| matches[title] = Set.new }
    return candidates if indexed.empty?

    years_by_kind = indexed.keys.group_by(&:first).transform_values { |keys| keys.map(&:last).to_set }
    each_row(directory, BASICS) do |line|
      imdb_id, kind, title, original, _, year, = line.split("\t", 7)
      category = TITLE_KINDS[kind]
      years = years_by_kind[category]
      next unless years && (years.include?(year) || years.include?(nil))

      [title, original].uniq.each do |name|
        normalized = MediaText.normalize(name)
        indexed.fetch([category, normalized, year], []).each { |local| candidates[local].add(imdb_id) }
        indexed.fetch([category, normalized, nil], []).each { |local| candidates[local].add(imdb_id) }
      end
    end
    candidates
  end

  def resolve_episodes(episodes, title_ids, directory)
    ids = {}
    indexed = Hash.new { |index, key| index[key] = [] }
    episodes.each do |episode|
      parent_id = title_ids[episode.media_collection]
      explicit_id = episode.local_imdb_id
      if ImdbItems::ID.match?(explicit_id.to_s) && explicit_id != parent_id
        ids[episode] = explicit_id
      elsif parent_id && episode.season && episode.episode
        indexed[[parent_id, episode.season.to_s, episode.episode.to_s]] << episode
      end
    end
    return ids if indexed.empty? || !File.file?(File.join(directory, EPISODES))

    candidates = Hash.new { |matches, title| matches[title] = Set.new }
    each_row(directory, EPISODES) do |line|
      imdb_id, parent_id, season, episode = line.chomp.split("\t", 4)
      indexed.fetch([parent_id, season, episode], []).each { |local| candidates[local].add(imdb_id) }
    end
    ids.merge(unique_matches(candidates))
  end

  def unique_matches(candidates)
    candidates.filter_map do |title, matches|
      [title, matches.first] if matches.one? && ImdbItems::ID.match?(matches.first.to_s)
    end.to_h
  end

  def read_ratings(directory, ids)
    ratings = {}
    each_row(directory, RATINGS) do |line|
      imdb_id, score, = line.split("\t", 3)
      ratings[imdb_id] = ImdbItems.community_rating(score) if ids.include?(imdb_id)
    end
    ratings
  end

  def each_row(directory, filename, &block)
    Zlib::GzipReader.open(File.join(directory, filename), encoding: "UTF-8") do |file|
      file.gets
      file.each_line(&block)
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
