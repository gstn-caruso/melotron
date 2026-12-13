class MovieCatalogMetadata
  WIKIDATA = "https://query.wikidata.org/sparql".freeze
  CINEMETA = "https://#{CommercialPosters::CATALOG_HOST}".freeze
  CINEMETA_LIVE = "https://cinemeta-live.strem.io".freeze
  ENTITY = %r{\Ahttps?://www\.wikidata\.org/entity/(Q\d+)\z}

  def initialize(client = CatalogMetadataClient.new)
    @client = client
  end

  def wikidata(films)
    ids, unlinked = films.partition { |film| imdb_id(film).present? }
    identifiers = ids.map { |film| "(#{film.id} #{imdb_id(film).to_json})" }
    entities = wikipedia_entities(unlinked).map { |id, entity| "(#{id} wd:#{entity})" }
    branches = []
    branches << "{ VALUES (?localId ?identifier) { #{identifiers.join(' ')} } ?film wdt:P345 ?identifier. }" if identifiers.any?
    branches << "{ VALUES (?localId ?film) { #{entities.join(' ')} } }" if entities.any?
    return {} if branches.empty?

    sparql = <<~SPARQL
      SELECT ?localId ?film ?imdb ?field ?value ?valueLabel ?billing ?role ?roleLabel ?roleName WHERE {
        { #{branches.join(' UNION ')} }
        {
          VALUES (?field ?property) { ("genre" wdt:P136) ("tag" wdt:P921) ("director" wdt:P57) }
          ?film ?property ?value.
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
    rows = response.fetch("results").fetch("bindings").map { |row| row.transform_values { |value| value.fetch("value") } }
    resolve_labels(rows)
    rows.group_by { |row| row.fetch("localId").to_i }.transform_values { |matches| wikidata_details(matches) }
  end

  def cinemeta(film)
    id = imdb_id(film) || search_cinemeta(film)
    return {} unless id

    details = cinemeta_by_id(id)
    return details if details.dig("credits", "director").present? && details.dig("credits", "cast").present?

    alternative = search_cinemeta(film)
    return details if alternative.nil? || alternative == id

    alternative_details = cinemeta_by_id(alternative)
    alternative_details.presence || details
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
      raise unless error.message.end_with?("HTTP 307")

      meta = @client.get("#{CINEMETA_LIVE}#{resource}")&.fetch("meta", {})
    end
    return {} unless meta && meta["id"] == id

    { "imdb_id" => id, "url" => "https://www.imdb.com/title/#{id}/", "genres" => Array(meta["genres"] || meta["genre"]),
      "credits" => { "director" => named_credits(meta["director"]), "cast" => named_credits(meta["cast"]) } }
  end

  def imdb_id(film)
    sources = film.imported_metadata
    id = sources.dig("cinemeta", "imdb_id") || sources.dig("wikidata", "imdb_id") ||
      film.official_imdb_match&.imdb_id || film.local_imdb_id
    ImdbItems.id_from(id)
  end

  def wikipedia_entities(films)
    articles = films.filter_map do |film|
      data = film.wikipedia_synopses
      next unless data["identity"] == film.imdb_identity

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
      { "name" => row.fetch("valueLabel"), "role" => role || row["roleName"] }.compact
    end
    { "url" => "https://www.wikidata.org/wiki/#{entity}", "imdb_id" => (imdb_ids.first if imdb_ids.one?),
      "tags" => fields.fetch("tag", []).pluck("valueLabel").uniq,
      "genres" => fields.fetch("genre", []).pluck("valueLabel").uniq,
      "credits" => { "director" => named_credits(fields.fetch("director", []).pluck("valueLabel").uniq), "cast" => cast.uniq } }.compact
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
    return unless film.year

    titles = [film.original_title, film.title].compact.flat_map do |title|
      short_title = title.sub(/\s+\([^()]*\z/, "")
      [short_title, *short_title.split(/\s+-\s+/), short_title.split(", ").first]
    end
    titles.compact.uniq.each do |title|
      query = URI.encode_uri_component(title)
      data = @client.get("#{CINEMETA}/catalog/movie/top/search=#{query}.json")
      candidates = Array(data&.fetch("metas", [])).select { |entry| ImdbItems::ID.match?(entry["id"].to_s) }
      same_year = candidates.select { |entry| MediaText.year(entry["releaseInfo"]) == film.year }
      exact = same_year.select { |entry| title_key(entry["name"]) == title_key(title) }
      return exact.first.fetch("id") if exact.one?
      return same_year.first.fetch("id") if same_year.one? && same_year.first == candidates.first

      adjacent = candidates.select do |entry|
        year = MediaText.year(entry["releaseInfo"])
        year && (year - film.year).abs == 1 && title_key(entry["name"]) == title_key(title)
      end
      return adjacent.first.fetch("id") if same_year.empty? && adjacent.one? && adjacent.first == candidates.first
    end
    nil
  end

  def title_key(title)
    MediaText.normalize(title).sub(/\Aeste es /, "").sub(/\A(?:the|el|la|los|las) /, "").delete(" ")
  end

  def named_credits(names)
    Array(names).filter_map { |name| { "name" => name } if name.is_a?(String) && name.present? }
  end
end
