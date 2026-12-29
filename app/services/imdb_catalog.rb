require "tmpdir"

class ImdbCatalog
  Unavailable = ImdbDataset::Unavailable

  DATA_HOST = ImdbDataset::DATA_HOST
  BASICS = "title.basics.tsv.gz".freeze
  RATINGS = ImdbDataset::RATINGS
  EPISODES = "title.episode.tsv.gz".freeze
  HEADERS = {
    BASICS => %w[tconst titleType primaryTitle originalTitle isAdult startYear endYear runtimeMinutes genres],
    RATINGS => ImdbDataset::RATINGS_HEADER,
    EPISODES => %w[tconst parentTconst seasonNumber episodeNumber]
  }.freeze
  TITLE_KINDS = {
    "movie" => "movie", "tvMovie" => "movie", "short" => "movie", "tvSpecial" => "movie", "video" => "movie",
    "tvSeries" => "series", "tvMiniSeries" => "series", "tvEpisode" => "episode"
  }.freeze
  MAX_DATASET_BYTES = ImdbDataset::MAX_DATASET_BYTES
  MAX_UNCOMPRESSED_BYTES = ImdbDataset::MAX_UNCOMPRESSED_BYTES
  MAX_LINE_BYTES = ImdbDataset::MAX_LINE_BYTES
  MAX_DOWNLOAD_SECONDS = ImdbDataset::MAX_DOWNLOAD_SECONDS
  MAX_READ_SECONDS = ImdbDataset::MAX_READ_SECONDS
  Match = Data.define(:imdb_id, :rating, :metadata)

  attr_reader :coverage, :pending

  def initialize(source = MediaSource.new, http: Net::HTTP)
    @dataset = ImdbDataset.new(headers: HEADERS, http: http, max_dataset_bytes: MAX_DATASET_BYTES,
      max_uncompressed_bytes: MAX_UNCOMPRESSED_BYTES, max_line_bytes: MAX_LINE_BYTES,
      max_download_seconds: MAX_DOWNLOAD_SECONDS, max_read_seconds: MAX_READ_SECONDS)
    @items = MediaItem.in_source(source).where(kind: MediaItem::SCREEN_KINDS).includes(:imdb_match_decisions, :imdb_title_match)
    @series = MediaCollection.in_source(source).where(kind: "series").includes(:imdb_match_decisions, :imdb_title_match)
  end

  def refresh(directory: nil, dry_run: false, limit: nil)
    raise ArgumentError, "El límite debe ser un entero positivo." if limit && (!limit.is_a?(Integer) || !limit.positive?)

    titles = @items.where(kind: "movie").order(:id).to_a + @series.order(:id).to_a +
      @items.where(kind: "episode").includes(media_collection: :imdb_match_decisions).order(:id).to_a
    titles = titles.first(limit) if limit
    @coverage = coverage_for(titles, {})
    @pending = []
    return 0 if titles.empty?
    return sync(directory, titles, dry_run: dry_run) if directory.present?

    Dir.mktmpdir("melotron-imdb") do |folder|
      files = [BASICS, RATINGS]
      files << EPISODES if titles.any? { |title| title.kind == "episode" }
      files.each { |filename| @dataset.download(filename, folder) }
      sync(folder, titles, dry_run: dry_run)
    end
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, Zlib::Error => error
    raise Unavailable, "No se pudo actualizar el catálogo de IMDb (#{error.class})."
  end

  def verified_match(directory:, kind:, imdb_id:)
    raise ArgumentError, "Se requiere el directorio del dataset IMDb." if directory.blank?
    raise ArgumentError, "Identificación inválida." unless %w[movie series].include?(kind) && ImdbItems::ID.match?(imdb_id.to_s)

    candidate = nil
    @dataset.each_row(directory, BASICS) do |fields|
      next unless fields.first == imdb_id
      raise ArgumentError, "El dataset contiene IDs duplicados." if candidate

      candidate = fields
    end
    unless candidate && TITLE_KINDS[candidate[1]] == kind
      raise ArgumentError, "El ID no identifica un título único del tipo indicado en el dataset."
    end

    rating, votes = read_ratings(directory, Set[imdb_id]).fetch(imdb_id, [nil, nil])
    Match.new(imdb_id, rating, basic_metadata(candidate).merge("num_votes" => votes).compact)
  end

  def publish_verified_match(entry, match)
    key = entry.is_a?(MediaCollection) ? :media_collection_id : :media_item_id
    publish_entry(entry, match, entry.imdb_title_match, key)
  end

  private

  def sync(directory, titles, dry_run:)
    episodes, standalone = titles.partition { |title| title.kind == "episode" }
    parent_scope = @series.where(id: episodes.filter_map(&:media_collection_id)).to_a
    title_ids, basics = resolve_titles(standalone | parent_scope, episodes, directory)
    episode_ids, relations = resolve_episodes(episodes, title_ids, directory)
    title_ids.merge!(episode_ids)
    # Episode IDs inferred from their parents are only known after the first
    # pass. Read just their records from the same compressed basics file.
    episode_data, incompatible = episode_basics(directory, episode_ids.values.to_set)
    basics.merge!(episode_data)
    title_ids.reject! { |title, id| title.kind == "episode" && incompatible.include?(id) }
    ratings = read_ratings(directory, titles.filter_map { |title| title_ids[title] }.to_set)
    matches = titles.filter_map do |title|
      id = title_ids[title]
      next unless id

      rating, votes = ratings.fetch(id, [nil, nil])
      metadata = basics.fetch(id, {}).merge(relations.fetch(title, {}))
      [title, Match.new(id, rating, metadata.merge("num_votes" => votes).compact)]
    end.to_h
    @coverage = coverage_for(titles, matches)
    dry_run ? matches.size : publish(titles, matches)
  end

  def resolve_titles(titles, episodes, directory)
    explicit = Hash.new { |index, id| index[id] = [] }
    indexed = Hash.new { |index, key| index[key] = [] }
    titles.each do |title|
      id = title.manually_confirmed_imdb_id || title.local_imdb_id
      if ImdbItems::ID.match?(id.to_s)
        explicit[id] << title
      elsif title.year || title.kind == "series"
        [title.title, title.original_title].compact.uniq.each do |name|
          indexed[[title.kind, MediaText.normalize(name), title.year&.to_s]] << title
        end
      end
    end

    years_by_kind = indexed.keys.group_by(&:first).transform_values { |keys| keys.map(&:last).to_set }
    episode_ids = episodes.filter_map(&:local_imdb_id).to_set
    matches = Hash.new { |index, title| index[title] = Set.new }
    metadata = {}
    @dataset.each_row(directory, BASICS) do |fields|
      id, type, primary, original, _, year, = fields
      next unless ImdbItems::ID.match?(id.to_s)

      kind = TITLE_KINDS[type]
      next unless kind

      # Use exact normalized title + year (or unique title for a yearless series).
      years = years_by_kind[kind]
      searchable = years && (years.include?(year) || years.include?(nil))
      episode_metadata = kind == "episode" && episode_ids.include?(id)
      next unless searchable || episode_metadata || explicit.key?(id)

      candidates = explicit.fetch(id, []).select { |title| title.kind == kind }
      if searchable
        [primary, original].uniq.each do |name|
          next unless value(name)

          normalized = MediaText.normalize(name)
          candidates = Array(candidates) + indexed.fetch([kind, normalized, year], []) + indexed.fetch([kind, normalized, nil], [])
        end
      end
      Array(candidates).uniq.each { |title| matches[title].add(id) }
      metadata[id] = basic_metadata(fields) if candidates.any? || episode_metadata
    end
    resolved = unique_matches(matches).reject { |title, id| title.imdb_candidate_rejected?(id) }
    @pending = titles.filter_map do |title|
      next if resolved.key?(title) || title.official_imdb_match

      candidates = matches[title].sort.map do |id|
        data = metadata.fetch(id)
        { imdb_id: id, title: data["primary_title"], year: data["start_year"], kind: title.kind,
          rejected: title.imdb_candidate_rejected?(id) }
      end
      reason = if candidates.many?
        "ambiguous"
      elsif candidates.one?
        "rejected"
      elsif title.local_imdb_id.present? || title.manually_confirmed_imdb_id.present?
        "identifier_not_found_or_incompatible"
      elsif title.year.nil? && title.kind == "movie"
        "missing_year"
      else
        "not_found"
      end
      { kind: title.kind, local_id: title.id, title: title.title, year: title.year, reason: reason, candidates: candidates }
    end
    [resolved, metadata]
  end

  def resolve_episodes(episodes, title_ids, directory)
    return [{}, {}] if episodes.empty?

    direct = Hash.new { |index, id| index[id] = [] }
    indexed = Hash.new { |index, key| index[key] = [] }
    episodes.each do |episode|
      parent_id = title_ids[episode.media_collection]
      id = episode.local_imdb_id
      if ImdbItems::ID.match?(id.to_s) && id != parent_id
        direct[id] << [episode, parent_id]
      elsif parent_id && episode.season && episode.episode
        indexed[[parent_id, episode.season, episode.episode]] << episode
      end
    end

    parents = indexed.keys.map(&:first).to_set
    candidates = Hash.new { |index, title| index[title] = Set.new }
    relations = {}
    incompatible = Set.new
    @dataset.each_row(directory, EPISODES) do |id, parent, season, episode|
      next unless parents.include?(parent) || direct.key?(id)
      next unless ImdbItems::ID.match?(id.to_s) && ImdbItems::ID.match?(parent.to_s)

      season, episode = number(season, minimum: 0), number(episode, minimum: 0)
      titles = indexed.fetch([parent, season, episode], [])
      explicit = direct.fetch(id, []).filter_map do |title, expected_parent|
        next if title.media_collection_id && !expected_parent
        next if expected_parent && expected_parent != parent
        next if title.season && title.season != season
        next if title.episode && title.episode != episode

        title
      end
      (titles + explicit).uniq.each { |title| candidates[title].add(id) }
      next unless titles.any? || explicit.any?

      relation = { "parent_imdb_id" => parent, "season_number" => season, "episode_number" => episode }.compact
      incompatible.add(id) if relations.key?(id) && relations[id] != relation
      relations[id] = relation
    end
    matches = unique_matches(candidates).reject { |_, id| incompatible.include?(id) }
    [matches, matches.transform_values { |id| relations.fetch(id) }]
  end

  def episode_basics(directory, ids)
    return [{}, Set.new] if ids.empty?

    metadata = {}
    incompatible = Set.new
    @dataset.each_row(directory, BASICS) do |fields|
      id, type = fields
      next unless ids.include?(id)

      if type == "tvEpisode"
        metadata[id] = basic_metadata(fields)
      else
        incompatible.add(id)
      end
    end
    [metadata, incompatible]
  end

  def unique_matches(candidates)
    candidates.filter_map do |title, matches|
      [title, matches.first] if matches.one?
    end.to_h
  end

  def basic_metadata(fields)
    _, _, primary, original, _, start_year, end_year, runtime, genres = fields
    genres = value(genres)&.split(",")&.filter_map { |genre| value(genre) }&.uniq
    { "primary_title" => value(primary), "original_title" => value(original), "start_year" => number(start_year),
      "end_year" => number(end_year), "runtime_minutes" => number(runtime), "genres" => genres.presence }.compact
  end

  def read_ratings(directory, ids)
    ratings = {}
    @dataset.each_row(directory, RATINGS) do |id, score, votes|
      next unless ids.include?(id)

      rating = ImdbItems.community_rating(score)
      ratings[id] = [rating, (number(votes, minimum: 0) if rating)]
    end
    ratings
  end

  def value(text)
    text.strip.presence unless text.nil? || text == "\\N"
  end

  def number(text, minimum: 1)
    parsed = Integer(value(text), 10, exception: false)
    parsed if parsed && parsed >= minimum
  end

  def coverage_for(titles, matches)
    titles.group_by(&:kind).transform_values do |entries|
      confirmed = entries.filter_map { |entry| matches[entry] }
      { total: entries.size, matched: confirmed.size, ratings: confirmed.count(&:rating),
        genres: confirmed.count { |match| match.metadata["genres"].present? },
        runtimes: confirmed.count { |match| match.metadata["runtime_minutes"].present? },
        votes: confirmed.count { |match| match.metadata.key?("num_votes") } }
    end
  end

  def publish(titles, matches)
    ImdbTitleMatch.transaction do
      titles.group_by(&:class).sum do |model, entries|
        key = model == MediaCollection ? :media_collection_id : :media_item_id
        scope = model == MediaCollection ? @series : @items
        current = scope.where(id: entries.map(&:id))
        current = current.includes(media_collection: :imdb_match_decisions) if model == MediaItem
        current = current.index_by(&:id)
        stored = ImdbTitleMatch.where(key => current.keys).index_by(&key)
        changed_relationships = []
        count = entries.count do |title|
          entry = current[title.id]
          next false unless entry && entry.imdb_match_identity == title.imdb_match_identity && entry.catalog_identity == title.catalog_identity

          match = matches[title]
          next false if match && (entry.imdb_candidate_rejected?(match.imdb_id) ||
            (entry.manually_confirmed_imdb_id.present? && entry.manually_confirmed_imdb_id != match.imdb_id))

          identity_may_change = entry.kind.in?(%w[movie series]) &&
            (match ? entry.catalog_imdb_id != match.imdb_id : stored[title.id] && !entry.imdb_identity_matches?(stored[title.id].media_identity))
          publish_entry(entry, match, stored[title.id], key)
          changed_relationships << entry.reload if identity_may_change
          match.present?
        end
        changed_relationships.group_by(&:source_key).each do |source_key, changed|
          CatalogSagaRelationshipDiscovery.new(source_key).incorporate(changed)
        end
        count
      end
    end
  end

  def publish_entry(entry, match, stored, key)
    snapshot = entry.catalog_metadata_snapshot
    if match
      rating = match.rating
      metadata = match.metadata
      if rating.nil? && stored&.imdb_id == match.imdb_id && entry.imdb_identity_matches?(stored.media_identity)
        rating = stored.rating
        previous = entry.imported_metadata.fetch("imdb", {})
        if previous["input_id"] == match.imdb_id && previous.key?("num_votes")
          metadata = metadata.merge("num_votes" => previous.fetch("num_votes"))
        end
      end

      values = { media_identity: entry.imdb_match_identity, imdb_id: match.imdb_id, rating: rating }
      if stored
        stored.update!(values) unless stored.attributes.slice(*values.keys.map(&:to_s)) == values.stringify_keys
      else
        ImdbTitleMatch.create!(values.merge(key => entry.id))
      end
      data = metadata.merge("url" => "https://www.imdb.com/title/#{match.imdb_id}/", "match_identity" => entry.imdb_match_identity)
      unless snapshot.content("imdb") == data.merge("input_id" => match.imdb_id)
        entry.update_columns(catalog_metadata: snapshot.recording("imdb", data, input_id: match.imdb_id, at: Time.current))
      end
    elsif stored && !entry.imdb_identity_matches?(stored.media_identity)
      # Absence or ambiguity is not evidence against a valid previous binding.
      stored.destroy!
    end
  end

end
