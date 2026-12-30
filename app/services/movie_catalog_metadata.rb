class MovieCatalogMetadata
  WIKIDATA = "https://query.wikidata.org/sparql".freeze
  CINEMETA = "https://#{CinemetaIdentityLookup::HOST}".freeze
  CINEMETA_LIVE = "https://cinemeta-live.strem.io".freeze
  ENTITY = %r{\Ahttps?://www\.wikidata\.org/entity/(Q\d+)\z}

  def initialize(client = CatalogMetadataClient.new)
    @client = client
  end

  def wikidata(films, references: nil)
    input_ids = films.filter_map do |film|
      id = references ? references[film.id] : imdb_id(film)
      [film.id, id] if ImdbItems::ID.match?(id.to_s)
    end.to_h
    identifiers = input_ids.map { |local_id, id| "(#{local_id} #{id.to_json})" }
    entities = if references
      references.select { |_, ref| CatalogPublicIdentity::QID.match?(ref.to_s) }
    else
      wikipedia_entities(films.reject { |film| input_ids.key?(film.id) }).to_h
    end
    entities = entities.map { |id, entity| "(#{id} wd:#{entity})" }
    branches = []
    branches << "{ VALUES (?localId ?identifier) { #{identifiers.join(' ')} } ?film wdt:P345 ?identifier. }" if identifiers.any?
    branches << "{ VALUES (?localId ?film) { #{entities.join(' ')} } }" if entities.any?
    return {} if branches.empty?

    sparql = <<~SPARQL
      SELECT ?localId ?film ?imdb ?field ?value ?valueLabel ?billing ?role ?roleLabel ?roleName ?gender WHERE {
        { #{branches.join(' UNION ')} }
        {
          VALUES (?field ?property) { ("genre" wdt:P136) ("tag" wdt:P921) ("country" wdt:P495) }
          ?film ?property ?value.
        } UNION {
          BIND("director" AS ?field)
          ?film wdt:P57 ?value.
          OPTIONAL { ?value wdt:P21 ?gender. }
        } UNION {
          BIND("franchise" AS ?field)
          ?film wdt:P8345 ?value.
          ?value wdt:P31 wd:Q196600.
        } UNION {
          BIND("film_series" AS ?field)
          ?film wdt:P179 ?value.
          ?value wdt:P31 wd:Q24856.
        } UNION {
          BIND("cast" AS ?field)
          ?film p:P161 ?statement.
          ?statement ps:P161 ?value.
          FILTER NOT EXISTS { ?statement wikibase:rank wikibase:DeprecatedRank. }
          OPTIONAL { ?statement pq:P1545 ?billing. }
          OPTIONAL { ?statement pq:P453 ?role. }
          OPTIONAL { ?statement pq:P4633 ?roleName. FILTER(LANG(?roleName) IN ("", "en", "es")) }
        }
        OPTIONAL { ?film wdt:P345 ?imdb. }
        SERVICE wikibase:label { bd:serviceParam wikibase:language "en,es,mul". }
      }
    SPARQL
    response = @client.get(WIKIDATA, query: sparql, format: "json")
    bindings = response.is_a?(Hash) && response.dig("results", "bindings")
    raise CatalogMetadataClient::Unavailable, "Wikidata: respuesta inválida" unless bindings.is_a?(Array)
    rows = bindings.map { |row| row.transform_values { |value| value.fetch("value") } }
    resolve_labels(rows)
    by_id = films.index_by(&:id)
    # Record the actual lookup identity even when Wikidata returned no unique
    # IMDb ID (or no metadata at all). Wikipedia-only requests have no IMDb input.
    results = (references || input_ids).transform_values { |id| { "input_id" => id } }
    rows.group_by { |row| row.fetch("localId").to_i }.each do |id, matches|
      film = by_id[id]
      next unless film

      reference = references&.fetch(id, nil)
      next if CatalogPublicIdentity::QID.match?(reference.to_s) && matches.any? { |row| row["film"].to_s[ENTITY, 1] != reference }
      data = matches.any? { |row| film.imdb_candidate_rejected?(row["imdb"]) } ? {} : wikidata_details(matches)
      results[id] = data.merge(results.fetch(id, {}))
    end
    results
  end

  # Targeted initial enrichment: only the canonical public IMDb IDs and the
  # two typed relationship properties; no local paths, titles or other details.
  def franchises(ids)
    raise ArgumentError, "Invalid franchise batch" unless ids.is_a?(Array) && (1..20).cover?(ids.size) &&
      ids.uniq.size == ids.size && ids.all? { |id| ImdbItems::ID.match?(id.to_s) }

    sparql = <<~SPARQL
      SELECT DISTINCT ?imdb ?film ?field ?value ?valueLabel WHERE {
        VALUES ?imdb { #{ids.map(&:to_json).join(' ')} }
        ?film wdt:P345 ?imdb.
        OPTIONAL {
          { BIND("franchise" AS ?field) ?film wdt:P8345 ?value. ?value wdt:P31 wd:Q196600. }
          UNION
          { BIND("film_series" AS ?field) ?film wdt:P179 ?value. ?value wdt:P31 wd:Q24856. }
        }
        SERVICE wikibase:label { bd:serviceParam wikibase:language "en,es,mul". }
      }
    SPARQL
    response = @client.get(WIKIDATA, query: sparql, format: "json")
    rows = response.fetch("results").fetch("bindings").map { |row| row.transform_values { |value| value.fetch("value") } }
    grouped = rows.group_by { |row| row.fetch("imdb") }
    ids.to_h do |id|
      matches = grouped.fetch(id, [])
      entities = matches.pluck("film").uniq
      relation = entities.one? && ENTITY.match?(entities.first.to_s) ? franchise_from(matches) : nil
      [id, relation]
    end
  rescue KeyError, NoMethodError, TypeError
    raise CatalogMetadataClient::Unavailable, "Wikidata: respuesta de franquicias inválida"
  end

  def cinemeta(film)
    id = imdb_id(film) || search_cinemeta(film)
    return {} unless id && !film.imdb_candidate_rejected?(id)

    cinemeta_by_id(id).merge("input_id" => id)
  end

  def cinemeta_series(id)
    cinemeta_by_id(id, kind: "series")
  end

  private

  def cinemeta_by_id(id, kind: "movie")
    resource = "/meta/#{kind}/#{id}.json"
    begin
      meta = @client.get("#{CINEMETA}#{resource}")&.fetch("meta", {})
    rescue CatalogMetadataClient::Unavailable => error
      raise unless error.status == 307

      meta = @client.get("#{CINEMETA_LIVE}#{resource}")&.fetch("meta", {})
    end
    return {} unless meta && meta["id"] == id

    runtime = meta["runtime"].to_s[/\A(\d+)\s*min\.?\z/i, 1]&.to_i
    { "imdb_id" => id, "url" => "https://www.imdb.com/title/#{id}/", "genres" => Array(meta["genres"] || meta["genre"]),
      "primary_title" => (meta["name"].presence if meta["name"].is_a?(String)), "start_year" => MediaText.year(meta["releaseInfo"]),
      "runtime_minutes" => (runtime if runtime&.positive?),
      "credits" => { "director" => named_credits(meta["director"]), "cast" => named_credits(meta["cast"]) } }.compact
  end

  def imdb_id(film)
    canonical = ImdbItems.id_from(film.catalog_imdb_id)
    return canonical if canonical

    sources = film.imported_metadata
    [sources.dig("cinemeta", "imdb_id"), sources.dig("wikidata", "imdb_id")]
      .filter_map { |id| ImdbItems.id_from(id) }.find { |id| !film.imdb_candidate_rejected?(id) }
  end

  def wikipedia_entities(films)
    articles = films.filter_map do |film|
      data = film.wikipedia_synopses
      next unless film.wikipedia_synopsis_current?

      article = data.fetch("translations").values.find { |entry| %w[es en].include?(entry["language"]) }
      [film.id, article] if article
    end
    articles.group_by { |_, article| article.fetch("language") }.flat_map do |language, entries|
      titles = entries.map { |_, article| article.fetch("article") }.uniq
      data = @client.get("https://#{language}.wikipedia.org/w/api.php", action: "query", prop: "pageprops",
        ppprop: "wikibase_item", titles: titles.join("|"), format: "json", formatversion: 2)
      pages = Array(data&.dig("query", "pages")).index_by { |page| page.fetch("title") }
      entries.filter_map do |id, article|
        entity = pages[article.fetch("article")]&.dig("pageprops", "wikibase_item")
        [id, entity] if entity.to_s.match?(/\AQ\d+\z/)
      end
    end.to_h
  end

  def wikidata_details(rows)
    entities = rows.pluck("film").uniq
    entity = entities.first.to_s[ENTITY, 1] if entities.one?
    return {} unless entity

    imdb_ids = rows.pluck("imdb").uniq.grep(ImdbItems::ID)
    fields = rows.reject { |row| row["valueLabel"].to_s.match?(/\A(?:Q\d+)?\z/) }.group_by { |row| row.fetch("field") }
    cast = fields.fetch("cast", []).sort_by { |row| Integer(row["billing"], exception: false) || 999 }.map do |row|
      role = row["roleLabel"].presence unless row["roleLabel"].to_s.match?(/\AQ\d+\z/)
      wikidata_person(row, role: role || row["roleName"])
    end
    { "url" => "https://www.wikidata.org/wiki/#{entity}", "imdb_id" => (imdb_ids.first if imdb_ids.one?),
      "franchise" => (franchise_from(rows) if imdb_ids.one?),
      "tags" => fields.fetch("tag", []).pluck("valueLabel").uniq,
      "genres" => fields.fetch("genre", []).pluck("valueLabel").uniq,
      "countries" => fields.fetch("country", []).pluck("valueLabel").uniq.presence,
      "credits" => { "director" => wikidata_directors(fields.fetch("director", [])), "cast" => cast.uniq } }.compact
  end

  def franchise_from(rows)
    # Prefer a direct media franchise over the narrower film series. Multiple
    # distinct claims in the chosen relation are ambiguous, even without labels.
    candidates = rows.select { |row| row["field"] == "franchise" }
    candidates = rows.select { |row| row["field"] == "film_series" } if candidates.empty?
    ids = candidates.pluck("value").uniq
    return unless ids.one?

    id = ids.first.to_s[ENTITY, 1]
    labels = candidates.pluck("valueLabel").uniq
    return unless id && labels.one? && labels.first != id && CatalogSagaRelationship.valid_title?(labels.first)

    { "id" => id, "title" => labels.first }
  end

  def wikidata_directors(rows)
    rows.group_by { |row| row.fetch("value") }.values.map do |variants|
      credit = wikidata_person(variants.first)
      claims = variants.filter_map { |row| row["gender"].to_s[ENTITY, 1] }.uniq.sort
      credit["gender_claims"] = claims if credit["person"] && claims.any?
      credit
    end
  end

  def wikidata_person(row, role: nil)
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => row.fetch("value").to_s[ENTITY, 1])
    { "name" => row.fetch("valueLabel"), "role" => role, "person" => identity&.attributes }.compact
  end

  def resolve_labels(rows)
    keys = %w[valueLabel roleLabel]
    ids = rows.flat_map { |row| row.values_at(*keys) }.uniq.grep(/\AQ\d+\z/)
    labels = ids.each_slice(50).flat_map do |batch|
      response = @client.get("https://www.wikidata.org/w/api.php", action: "wbgetentities", props: "labels",
        ids: batch.join("|"), languages: "en|es|mul", format: "json")
      response.fetch("entities").filter_map do |id, entity|
        name = %w[en es mul].filter_map { |language| entity.dig("labels", language, "value") }.first
        [id, name] if name
      end
    end.to_h
    rows.each do |row|
      keys.each { |key| row[key] = labels.fetch(row[key], row[key]) }
    end
  end

  def search_cinemeta(film)
    CinemetaIdentityLookup.new { |resource| @client.get("#{CINEMETA}#{resource}") }.movie_id(film)
  end

  def named_credits(names)
    Array(names).filter_map { |name| { "name" => name } if name.is_a?(String) && name.present? }
  end
end
