require "net/http"

class WikipediaFilmSynopses
  class Unavailable < StandardError; end

  LANGUAGES = %w[es en].freeze
  USER_AGENT = CatalogMetadataClient::USER_AGENT
  PLOT_HEADING = /^={2,6}\s*(?:argumento|sinopsis|trama|plot|synopsis)\s*={2,6}[ \t]*$/i
  HEADING = /^={2,6}.+?={2,6}[ \t]*$/
  FILM_TITLE_SUFFIX = /\s+\((?:(?:\d{4} )?film|(?:película|documental)(?: de \d{4})?|\d{4})\)\z/i
  FILM_WORD = /\b(?:film|película|filme|documental|documentary)\b/i

  def initialize(source = MediaSource.new, client: nil)
    @client = client
    @films = MediaItem.in_source(source).where(kind: "movie").includes(:imdb_title_match, :imdb_match_decisions)
  end

  def import
    CatalogProviderLookupLock.synchronize { import_pending }
  rescue CatalogProviderLookupLock::Busy => error
    raise Unavailable, error.message
  end

  private def import_pending
    films = @films.reload.reject { |film| CatalogPublicIdentity.public_only?(film) }
    refreshed_count = refresh_truncated_synopses(films)
    pending = films.filter_map do |film|
      imdb_id = film.catalog_imdb_id
      [film, imdb_id] unless imported?(film, imdb_id)
    end
    imdb_ids = pending.map(&:last).uniq.grep(ImdbItems::ID)
    linked_articles = imdb_ids.each_slice(25).flat_map { |ids| article_links(ids) }.to_h
    synopses = {}

    imported_count = pending.sum do |film, imdb_id|
      articles = linked_articles[imdb_id].presence
      articles ||= articles_for_title(film) if film.imdb_name_match_allowed?
      next 0 if articles.blank?

      translations = synopses[articles] ||= articles.filter_map do |language, title|
        synopsis = article_synopsis(language, title)
        [language, synopsis] if synopsis
      end.to_h
      next 0 if translations.empty?

      data = { identity: film.imdb_identity, imdb_id: imdb_id, translations: translations }
      save_synopses(film, data)
    end
    refreshed_count + imported_count
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, JSON::ParserError => error
    raise Unavailable, "No se pudieron completar las sinopsis de Wikipedia (#{error.class})."
  end

  # No title search: the daily job supplies a verified public IMDb ID.
  def verified_article_links(ids)
    raise ArgumentError, "Invalid IMDb batch" unless ids.size.between?(1, 25) && ids.all? { |id| ImdbItems::ID.match?(id.to_s) }

    article_links(ids.uniq).to_h
  end

  def verified_synopses(id, articles: nil)
    return {} unless ImdbItems::ID.match?(id.to_s) || CatalogPublicIdentity::QID.match?(id.to_s)

    articles ||= CatalogPublicIdentity::QID.match?(id) ? entity_articles(id) : verified_article_links([id]).fetch(id, [])
    translations = articles.filter_map do |language, title|
      synopsis = article_synopsis(language, title)
      [language, synopsis.stringify_keys] if synopsis
    end.to_h
    return {} if translations.empty?

    language, synopsis = translations.first
    article = URI.encode_www_form_component(synopsis.fetch("article").tr(" ", "_")).gsub("+", "%20")
    { "url" => "https://#{language}.wikipedia.org/wiki/#{article}", "translations" => translations }
  end

  private

  def imported?(film, imdb_id)
    film.wikipedia_synopses.values_at("identity", "imdb_id") == [film.imdb_identity, imdb_id]
  end

  def refresh_truncated_synopses(films)
    refreshed = {}
    films.sum do |film|
      data = film.wikipedia_synopses
      next 0 unless film.wikipedia_synopsis_current?

      translations = data.fetch("translations")
      updated = translations.transform_values do |synopsis|
        next synopsis if synopsis["full_excerpt"] || !synopsis.fetch("text").end_with?("...")

        article = synopsis.values_at("language", "article")
        refreshed[article] ||= article_synopsis(*article)&.stringify_keys
        refreshed[article] || synopsis
      end
      next 0 if translations == updated

      save_synopses(film, data.merge("translations" => updated))
    end
  end

  def save_synopses(film, data)
    updated = MediaItem.where(id: film.id, source_key: film.source_key, available: true, kind: "movie", title: film.title,
      original_title: film.original_title, year: film.year, imdb_id: film.imdb_id).update_all(wikipedia_synopses: data)
    PrepareBriefSynopsisJob.notify(film) if updated.positive? && film.reload_current_catalog_entry
    updated
  end

  def entity_articles(qid)
    query = <<~SPARQL
      SELECT DISTINCT ?film ?es ?en WHERE {
        BIND(wd:#{qid} AS ?film)
        OPTIONAL { ?es schema:about ?film; schema:isPartOf <https://es.wikipedia.org/>. }
        OPTIONAL { ?en schema:about ?film; schema:isPartOf <https://en.wikipedia.org/>. }
      }
    SPARQL
    bindings = json("https://query.wikidata.org/sparql", query: query, format: "json").dig("results", "bindings")
    return [] unless bindings.is_a?(Array) && bindings.one? && bindings.first.dig("film", "value").to_s.match?(%r{\Ahttps?://www\.wikidata\.org/entity/#{qid}\z})

    LANGUAGES.filter_map do |language|
      prefix = "https://#{language}.wikipedia.org/wiki/"
      link = bindings.first.dig(language, "value").to_s
      [language, URI::DEFAULT_PARSER.unescape(link.delete_prefix(prefix))] if link.start_with?(prefix)
    end
  end

  def article_links(imdb_ids)
    ids = imdb_ids.map { |id| %("#{id}") }.join(" ")
    query = <<~SPARQL
      SELECT DISTINCT ?imdb ?film ?es ?en WHERE {
        VALUES ?imdb { #{ids} }
        ?film wdt:P345 ?imdb.
        OPTIONAL { ?es schema:about ?film; schema:isPartOf <https://es.wikipedia.org/>. }
        OPTIONAL { ?en schema:about ?film; schema:isPartOf <https://en.wikipedia.org/>. }
      }
    SPARQL
    bindings = json("https://query.wikidata.org/sparql", query: query, format: "json").dig("results", "bindings")
    raise Unavailable, "Wikidata: respuesta de artículos inválida" unless bindings.is_a?(Array)
    bindings.group_by { |row| row.dig("imdb", "value") }.filter_map do |imdb_id, matches|
      next unless imdb_ids.include?(imdb_id) && matches.one?

      titles = LANGUAGES.filter_map do |language|
        prefix = "https://#{language}.wikipedia.org/wiki/"
        link = matches.first.dig(language, "value").to_s
        [language, URI::DEFAULT_PARSER.unescape(link.delete_prefix(prefix))] if link.start_with?(prefix)
      end
      [imdb_id, titles]
    end
  end

  def articles_for_title(film)
    return if film.year.nil?

    titles = [film.title, film.original_title].compact.map { |title| MediaText.normalize(title) }.uniq
    LANGUAGES.each do |language|
      other_language = LANGUAGES.find { |code| code != language }
      search_title = language == "en" ? film.original_title.presence || film.title : film.title
      film_word = language == "es" ? "película" : "film"
      search = %(intitle:"#{search_title.delete('"')}" #{film.year} #{film_word})
      data = json("https://#{language}.wikipedia.org/w/api.php", action: "query", generator: "search",
        gsrsearch: search, gsrnamespace: 0, gsrlimit: 8, prop: "extracts|langlinks|pageprops",
        exintro: 1, explaintext: 1, exlimit: "max", lllang: other_language, ppprop: "disambiguation",
        format: "json", formatversion: 2, maxlag: 5)
      matches = Array(data.dig("query", "pages")).select do |page|
        article_name = MediaText.normalize(page.fetch("title").sub(FILM_TITLE_SUFFIX, ""))
        lead = page["extract"].to_s.lines.first.to_s.first(260)
        !page.dig("pageprops", "disambiguation") && titles.include?(article_name) &&
          FILM_WORD.match?(lead) && MediaText.year(lead) == film.year
      end
      next unless matches.one?

      page = matches.first
      articles = [[language, page.fetch("title")]]
      alternate_title = page.dig("langlinks", 0, "title")
      articles << [other_language, alternate_title] if alternate_title.present?
      return articles
    end
    nil
  end

  def article_synopsis(language, title)
    data = json("https://#{language}.wikipedia.org/w/api.php", action: "query", prop: "extracts",
      explaintext: 1, exsectionformat: "wiki", titles: title, redirects: 1, format: "json", formatversion: 2, maxlag: 5)
    article = data.dig("query", "pages", 0)
    return unless article && article["extract"].present?

    lead, plot = article["extract"].split(PLOT_HEADING, 2)
    section = (plot || lead).split(HEADING, 2).first.to_s.strip
    text = section.split(/\n\s*\n/).first.to_s.squish.presence
    return unless text

    { text: text, language: language, article: article.fetch("title"), full_excerpt: true }
  end

  def json(url, **parameters)
    if @client
      data = @client.get(url, **parameters)
      raise CatalogMetadataClient::Unavailable, "Wikipedia: invalid response" unless data.is_a?(Hash) && !data.key?("error")
      return data
    end

    uri = URI(url)
    uri.query = URI.encode_www_form(parameters)
    request = Net::HTTP::Get.new(uri, "User-Agent" => USER_AGENT, "Accept" => "application/json")
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 15) do |http|
      http.request(request)
    end
    unless response.is_a?(Net::HTTPSuccess)
      raise Unavailable, "#{uri.host} devolvió HTTP #{response.code} al consultar las sinopsis."
    end

    data = JSON.parse(response.body)
    if data["error"]
      raise Unavailable, "#{uri.host} devolvió un error al consultar las sinopsis (#{data.dig('error', 'code')})."
    end

    data
  end
end
