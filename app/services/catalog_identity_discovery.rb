# One work at a time. Match public identity with exact title/type/year or
# explicit parent/position evidence; never publish a ranked search guess.
class CatalogIdentityDiscovery
  Result = Data.define(:data, :reason)
  WIKIDATA = MovieCatalogMetadata::WIKIDATA
  CINEMETA = MovieCatalogMetadata::CINEMETA
  TYPES = { "movie" => "Q11424", "series" => "Q5398426", "episode" => "Q21191270", "video" => "Q11424" }.freeze
  MAX_CANDIDATES = 4

  def initialize(client)
    @client = client
    @series = {}
  end

  def discover(entry)
    return Result.new({}, "rejected_identity") if entry.current_imdb_decisions.any? && !entry.manually_confirmed_imdb_id
    return discover_episode(entry) if entry.kind == "episode"
    return Result.new({}, "unsupported_type") unless TYPES.key?(entry.kind)
    return Result.new({}, "unsupported_video_type") if entry.kind == "video" && !video_classification(entry)
    return Result.new({}, "missing_title") if names(entry).empty?

    if entry.year.present? || entry.local_imdb_id.present?
      result = wikidata_title(entry)
      return result unless result.reason == "not_found" && entry.kind.in?(%w[movie series])
    elsif entry.kind != "series"
      return Result.new({}, "missing_year")
    end
    cinemeta_title(entry)
  end

  private

  def names(entry)
    [entry.title, entry.original_title].filter_map { |title| title.to_s.squish.presence if title.to_s.bytesize <= 256 }.uniq
  end

  def literal(value)
    value.to_json
  end

  def matching_title?(entry, title)
    key = MediaText.normalize(title)
    key.present? && names(entry).any? { |name| MediaText.normalize(name) == key }
  end

  def video_classification(entry)
    case MediaText.normalize(entry.category)
    when "documental", "documentales"
      "{ ?work wdt:P31/wdt:P279* wd:Q93204. } UNION { ?work wdt:P136/wdt:P279* wd:Q93204. }"
    when "recitales", "recital"
      "{ ?work wdt:P31/wdt:P279* wd:Q430525. } UNION { ?work wdt:P136/wdt:P279* wd:Q430525. }"
    end
  end

  def wikidata_title(entry)
    labels = names(entry).flat_map { |name| %w[es en ja mul].map { |lang| "#{literal(name)}@#{lang}" } }.join(" ")
    type = TYPES.fetch(entry.kind)
    classification = video_classification(entry)
    hint = entry.local_imdb_id
    query = <<~SPARQL
      SELECT DISTINCT ?work ?title ?imdb ?year WHERE {
        VALUES ?title { #{labels} }
        ?work (rdfs:label|skos:altLabel|wdt:P1476) ?title; wdt:P31/wdt:P279* wd:#{type}.
        #{"{ #{classification} }" if entry.kind == "video" && classification}
        #{"?work wdt:P345 #{literal(hint)}." if ImdbItems::ID.match?(hint.to_s)}
        OPTIONAL { ?work wdt:P345 ?imdb. }
        OPTIONAL { ?work (wdt:P577|wdt:P580) ?date. BIND(YEAR(?date) AS ?year) }
      } LIMIT 100
    SPARQL
    rows = query_rows(query)
    return Result.new({}, "ambiguous") if rows.size >= 100

    matches = rows.group_by { |row| row["work"] }.filter_map do |url, candidates|
      qid = url.to_s[%r{\Ahttps?://www\.wikidata\.org/entity/(Q[1-9]\d*)\z}, 1]
      next unless qid && candidates.any? { |row| matching_title?(entry, row["title"]) }
      years = candidates.filter_map { |row| Integer(row["year"], exception: false) }.uniq
      next if entry.year && years.min != entry.year
      ids = candidates.pluck("imdb").compact.uniq
      next if ids.many? || ids.any? { |id| !ImdbItems::ID.match?(id) || entry.imdb_candidate_rejected?(id) }
      next if hint && ids != [hint]

      { "provider" => "wikidata", "qid" => qid, "imdb_id" => ids.first, "entity_url" => "https://www.wikidata.org/wiki/#{qid}",
        "year" => years.min, "evidence" => hint ? "exact_title_type_explicit_id" : "exact_title_type_year" }.compact
    end
    unique(matches)
  end

  def cinemeta_title(entry)
    return Result.new({}, "missing_year") unless entry.year || entry.kind == "series" || entry.local_imdb_id
    return Result.new({}, "unsupported_type") unless entry.kind.in?(%w[movie series])

    candidates = names(entry).flat_map do |name|
      query = URI.encode_uri_component(name)
      data = fetch_cinemeta("/catalog/#{entry.kind}/top/search=#{query}.json")
      Array(data&.fetch("metas", [])).select do |candidate|
        ImdbItems::ID.match?(candidate["id"].to_s) && candidate["type"] == entry.kind && matching_title?(entry, candidate["name"]) &&
          (!entry.year || MediaText.year(candidate["releaseInfo"]) == entry.year) &&
          (!entry.local_imdb_id || candidate["id"] == entry.local_imdb_id) && !entry.imdb_candidate_rejected?(candidate["id"])
      end
    end.uniq { |candidate| candidate["id"] }
    return Result.new({}, "ambiguous") if candidates.size > MAX_CANDIDATES

    matches = candidates.filter_map do |candidate|
      id = candidate.fetch("id")
      meta = cinemeta(entry.kind, id)
      next unless meta && matching_title?(entry, meta["name"]) && (!entry.year || MediaText.year(meta["releaseInfo"]) == entry.year)
      evidence = if entry.year then "exact_title_type_year"
      elsif entry.local_imdb_id then "exact_title_type_explicit_id"
      elsif (anchors = series_evidence(entry, meta)).size == 2 then "exact_title_type_two_episodes"
      end
      next unless evidence

      { "provider" => "cinemeta", "imdb_id" => id, "entity_url" => "#{CINEMETA}/meta/#{entry.kind}/#{id}.json", "evidence" => evidence, "episode_evidence" => anchors }.compact
    end
    unique(matches, absent: entry.year || entry.local_imdb_id ? "not_found" : "insufficient_series_evidence")
  end

  def discover_episode(entry)
    parent = entry.media_collection
    ref = CatalogPublicIdentity.parent_reference(entry)
    return Result.new({}, "missing_parent_identity") unless ref
    return Result.new({}, "missing_episode_position") unless valid_position?(entry.season, entry.episode)

    imdb = CatalogPublicIdentity.imdb_reference(parent)
    return wikidata_episode(entry, ref) unless imdb
    meta = cinemeta("series", imdb)
    matches = Array(meta&.fetch("videos", [])).select { |video| [video["season"], video["episode"]] == [entry.season, entry.episode] }
    return Result.new({}, "ambiguous") if matches.size > 1
    video = matches.first
    return wikidata_episode(entry, ref) unless video && video["title"].is_a?(String) && video["title"].present?
    return Result.new({}, "title_conflict") if meaningful?(entry.title) && !matching_title?(entry, video["title"])
    video_id = video["id"].to_s
    return Result.new({}, "ambiguous") unless Array(meta["videos"]).count { |candidate| candidate["id"].to_s == video_id } == 1
    return Result.new({}, "incompatible_episode_identifier") unless video_id == "#{imdb}:#{entry.season}:#{entry.episode}" || ImdbItems::ID.match?(video_id)
    return Result.new({}, "incompatible_episode_identifier") if ImdbItems::ID.match?(video_id) && (video_id == imdb || entry.imdb_candidate_rejected?(video_id))
    if entry.local_imdb_id.present? && entry.local_imdb_id != video_id
      # An explicit local episode identifier is stronger than a parent-scoped
      # synthetic ID or a conflicting remote record. Only accept independently
      # corroborated Wikidata evidence for that same explicit ID.
      verified = wikidata_episode(entry, ref)
      return verified if verified.data.present?
      return Result.new({}, "explicit_episode_id_conflict")
    end
    data = { "provider" => "cinemeta_episode", "parent" => ref, "season" => entry.season, "episode" => entry.episode,
      "episode_ref" => video_id, "primary_title" => video["title"].first(256), "description" => video["overview"].to_s.first(3000).presence,
      "entity_url" => "#{CINEMETA}/meta/series/#{imdb}.json", "evidence" => "verified_parent_position" }.compact
    # A parent-scoped synthetic ID is not a standalone IMDb match. A bona fide
    # IMDb episode identifier can be used for public lookup, never dataset rating.
    data["imdb_id"] = video_id if ImdbItems::ID.match?(video_id)
    Result.new(data, nil)
  end

  def wikidata_episode(entry, ref)
    parent_binding = if CatalogPublicIdentity::QID.match?(ref)
      "BIND(wd:#{ref} AS ?parent)"
    elsif ImdbItems::ID.match?(ref)
      "?parent wdt:P345 #{literal(ref)}; wdt:P31/wdt:P279* wd:Q5398426."
    else
      return Result.new({}, "missing_parent_identity")
    end
    # Require an explicit ordered season and the episode ordinal within that
    # season, not the often-global ordinal of an episode in the whole series.
    query = <<~SPARQL
      SELECT DISTINCT ?parent ?season ?work ?title ?imdb WHERE {
        #{parent_binding}
        ?season wdt:P31/wdt:P279* wd:Q3464665.
        { ?season p:P179 ?seasonLink. ?seasonLink ps:P179 ?parent; pq:P1545 #{literal(entry.season.to_s)}. }
        UNION { ?parent p:P527 ?seasonLink. ?seasonLink ps:P527 ?season; pq:P1545 #{literal(entry.season.to_s)}. }
        ?work wdt:P31/wdt:P279* wd:Q21191270; p:P179 ?episodeLink.
        ?episodeLink ps:P179 ?season; pq:P1545 #{literal(entry.episode.to_s)}.
        OPTIONAL { ?work (rdfs:label|wdt:P1476) ?title. FILTER(LANG(?title) IN ("es","en","ja","mul")) }
        OPTIONAL { ?work wdt:P345 ?imdb. }
      } LIMIT 100
    SPARQL
    rows = query_rows(query)
    return Result.new({}, "ambiguous") if rows.size >= 100 || rows.pluck("parent").uniq.many? || rows.pluck("season").uniq.many?
    candidates = rows.group_by { |row| row["work"] }.filter_map do |url, matches|
      qid = url.to_s[%r{\Ahttps?://www\.wikidata\.org/entity/(Q[1-9]\d*)\z}, 1]
      season_qid = matches.first["season"].to_s[%r{\Ahttps?://www\.wikidata\.org/entity/(Q[1-9]\d*)\z}, 1]
      next unless qid && season_qid
      titles = matches.pluck("title").compact.uniq
      next if meaningful?(entry.title) && titles.none? { |title| matching_title?(entry, title) }
      ids = matches.pluck("imdb").compact.uniq
      next if ids.many? || ids.any? { |id| !ImdbItems::ID.match?(id) || entry.imdb_candidate_rejected?(id) }
      next if entry.local_imdb_id && ids != [entry.local_imdb_id]
      { "provider" => "wikidata", "qid" => qid, "imdb_id" => ids.first, "parent" => ref, "season" => entry.season, "episode" => entry.episode,
        "season_qid" => season_qid, "primary_title" => (titles.first if titles.one?), "entity_url" => "https://www.wikidata.org/wiki/#{qid}",
        "evidence" => "verified_parent_season_ordinal" }.compact
    end
    unique(candidates)
  end

  def series_evidence(entry, meta)
    local = entry.available_items.where(kind: "episode").filter_map do |episode|
      { "id" => episode.id, "season" => episode.season, "episode" => episode.episode, "title" => MediaText.normalize(episode.title) } if valid_position?(episode.season, episode.episode) && meaningful?(episode.title)
    end
    remote = Array(meta["videos"]).group_by { |video| [video["season"], video["episode"]] }
    local.group_by { |row| row.values_at("season", "episode") }.filter_map do |position, variants|
      titles = variants.pluck("title").uniq
      matches = remote[position]
      variants.min_by { |row| row["id"] } if titles.one? && matches&.one? && titles.first == MediaText.normalize(matches.first["title"])
    end.first(2)
  end

  def valid_position?(season, episode)
    season.is_a?(Integer) && season >= 0 && episode.is_a?(Integer) && episode >= 0
  end

  def meaningful?(title)
    key = MediaText.normalize(title)
    key.present? && !key.match?(/\A(?:(?:episode|episodio|capitulo|chapter|ep)\s*[#.: -]*\d+(?:\s+\d+)?|s\d+e\d+|\d+)\z/)
  end

  def cinemeta(kind, id)
    return unless ImdbItems::ID.match?(id.to_s)
    if kind == "series"
      @series[id] = fetch_cinemeta("/meta/#{kind}/#{id}.json")&.fetch("meta", {}) unless @series.key?(id)
      meta = @series[id]
    else
      meta = fetch_cinemeta("/meta/#{kind}/#{id}.json")&.fetch("meta", {})
    end
    meta if meta.is_a?(Hash) && meta["id"] == id && meta["type"] == kind
  end

  def fetch_cinemeta(path)
    @client.get("#{CINEMETA}#{path}")
  rescue CatalogMetadataClient::Unavailable => error
    raise unless error.status == 307
    @client.get("#{MovieCatalogMetadata::CINEMETA_LIVE}#{path}")
  end

  def query_rows(query)
    response = @client.get(WIKIDATA, query: query, format: "json")
    rows = response.is_a?(Hash) && response.dig("results", "bindings")
    raise CatalogMetadataClient::Unavailable, "Wikidata: respuesta de identidad inválida" unless rows.is_a?(Array)
    rows.map { |row| row.transform_values { |value| value.fetch("value") } }
  end

  def unique(matches, absent: "not_found")
    matches = matches.uniq
    return Result.new(matches.first, nil) if matches.one?
    Result.new({}, matches.empty? ? absent : "ambiguous")
  end
end
