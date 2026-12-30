require "net/http"

class WikidataFilmSources
  class Unavailable < StandardError; end

  ENDPOINT = "https://query.wikidata.org/sparql".freeze
  ENTITY = %r{\Ahttps?://www\.wikidata\.org/entity/(Q\d+)\z}
  ROTTEN_TOMATOES_IDS = {
    "movie" => %r{\Am/[a-z0-9_-]+\z},
    "series" => %r{\Atv/[a-z0-9_-]+\z},
    "episode" => %r{\Atv/[a-z0-9_-]+/s\d+/e\d+\z}
  }.freeze
  LETTERBOXD_ID = /\A[a-z0-9_:-]+\z/

  def initialize(source = MediaSource.new, client: nil)
    @client = client
    @items = MediaItem.in_source(source).where(kind: MediaItem::SCREEN_KINDS).includes(:imdb_title_match, :imdb_match_decisions, media_collection: :imdb_match_decisions)
    @series = Series.in_source(source).includes(:imdb_title_match, :imdb_match_decisions)
  end

  def refresh
    CatalogProviderLookupLock.synchronize do
      refresh_titles(@series, :media_collection_id) + refresh_titles(@items, :media_item_id)
    end
  rescue CatalogProviderLookupLock::Busy => error
    raise Unavailable, error.message
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, JSON::ParserError => error
    raise Unavailable, "No se pudieron actualizar las fuentes de Wikidata (#{error.class})."
  end

  # Bounded verified public-ID lookup; persistence is owned by the daily job,
  # which revalidates the captured entry identity after the network request.
  def verified_sources(entries)
    raise ArgumentError, "Invalid source batch" unless entries.size.between?(1, 25)

    ids = entries.map { |entry| [entry, CatalogPublicIdentity.reference(entry)] }
    raise ArgumentError, "Unverified identity" unless ids.all? { |_, id| id.present? }

    matches = lookup(ids.map { |entry, id| [entry, CatalogPublicIdentity::QID.match?(id) ? "wd:#{id}" : id.to_json] })
    ids.to_h do |entry, ref|
      rows = matches.fetch(entry.id.to_s, [])
      rows = [] if CatalogPublicIdentity::QID.match?(ref) && rows.any? { |row| row["film"].to_s[ENTITY, 1] != ref }
      [entry.id, sources_for(entry, rows)]
    end
  end

  private

  def refresh_titles(scope, title_key)
    scope.filter_map do |title|
      next if CatalogPublicIdentity.public_only?(title)

      identifier = lookup_identifier(title)
      [title, identifier, title.wikidata_film_identity] if identifier
    end.each_slice(25).sum do |titles|
      matches = lookup(titles)
      FilmSource.transaction do
        records = titles.flat_map do |title, identifier, identity|
          title.with_current_catalog_lock do
            next [] unless title.available? && title.wikidata_film_identity == identity && lookup_identifier(title) == identifier

            sources_for(title, matches.fetch(title.id.to_s, [])).each { |record| record[title_key] = title.id }
          end || []
        end
        FilmSource.upsert_all(records, unique_by: [title_key, :provider, :origin]) if records.present?
        records.map { |record| record.fetch(title_key) }.uniq.size
      end
    end
  end

  def lookup_identifier(film)
    imdb_id = film.catalog_imdb_id
    return %("#{imdb_id}") if ImdbItems::ID.match?(imdb_id.to_s)
    return unless film.kind == "movie"

    data = film.wikipedia_synopses
    return unless film.wikipedia_synopsis_current?

    synopsis = data.fetch("translations").values.first
    return unless synopsis && I18n.available_locales.map(&:to_s).include?(synopsis["language"])

    article = URI.encode_www_form_component(synopsis.fetch("article").tr(" ", "_"))
    "<https://#{synopsis.fetch('language')}.wikipedia.org/wiki/#{article}>"
  end

  def lookup(films)
    branches = films.group_by { |_film, identifier| identifier.start_with?('"') ? :imdb : (identifier.start_with?("wd:") ? :entity : :article) }.map do |kind, entries|
      identifiers = entries.map { |film, identifier| "(#{film.id} #{identifier})" }.join(" ")
      match = case kind
      when :imdb then "?film wdt:P345 ?identifier."
      when :entity then "BIND(?identifier AS ?film)"
      else "?identifier schema:about ?film."
      end
      "{ VALUES (?localId ?identifier) { #{identifiers} } #{match} }"
    end
    sparql = <<~SPARQL
      SELECT DISTINCT ?localId ?film ?rottenTomatoes ?letterboxd ?provider ?score ?method ?date WHERE {
        #{branches.join(" UNION ")}
        OPTIONAL { ?film wdt:P1258 ?rottenTomatoes. }
        OPTIONAL { ?film wdt:P6127 ?letterboxd. }
        OPTIONAL {
          VALUES ?provider { wd:Q105584 wd:Q18709181 }
          ?film p:P444 ?statement.
          ?statement pq:P447 ?provider; ps:P444 ?score.
          FILTER NOT EXISTS { ?statement wikibase:rank wikibase:DeprecatedRank. }
          OPTIONAL { ?statement pq:P459 ?method. }
          OPTIONAL { ?statement pq:P585 ?date. }
        }
      }
    SPARQL
    query(sparql).group_by { |row| row.fetch("localId") }
  end

  def sources_for(film, matches)
    entities = matches.pluck("film").uniq
    entity = entities.first.to_s[ENTITY, 1] if entities.one?
    return [] unless entity

    sources = []
    rotten_id = matches.pluck("rottenTomatoes").compact.uniq
    letterboxd_id = matches.pluck("letterboxd").compact.uniq
    if rotten_id.one? && ROTTEN_TOMATOES_IDS.fetch(film.kind, ROTTEN_TOMATOES_IDS.fetch("movie")).match?(rotten_id.first)
      rating = latest_rating(matches, "Q105584") do |row|
        row["score"].to_s[/\A(100|[0-9]{1,2})%\z/, 1]&.to_i if row["method"].to_s[ENTITY, 1] == "Q108403393"
      end
      sources << source_row(film, "rotten_tomatoes", "https://www.rottentomatoes.com/#{rotten_id.first}", entity, rating)
    end
    if %w[movie video].include?(film.kind) && letterboxd_id.one? && LETTERBOXD_ID.match?(letterboxd_id.first)
      rating = latest_rating(matches, "Q18709181") do |row|
        score = row["score"].to_s[/\A(\d+(?:\.\d+)?)\/5\z/, 1]
        FilmSource.letterboxd_rating(score)
      end
      sources << source_row(film, "letterboxd", "https://letterboxd.com/film/#{letterboxd_id.first}/", entity, rating)
    end
    sources
  end

  def latest_rating(matches, provider)
    candidates = matches.filter_map do |row|
      next unless row["provider"].to_s[ENTITY, 1] == provider

      score = yield row
      next unless score

      date = Date.iso8601(row["date"].first(10)) if row["date"].to_s.match?(/\A\d{4}-\d{2}-\d{2}T/)
      [score, date]
    end.uniq
    most_recent = candidates.filter_map(&:last).max
    latest = candidates.select { |_score, date| date == most_recent }
    latest.first if latest.one?
  end

  def source_row(film, provider, url, entity, rating)
    score, date = rating
    { media_identity: CatalogPublicIdentity.film_source_identity(film), provider: provider, origin: "wikidata",
      url: url, origin_url: "https://www.wikidata.org/wiki/#{entity}", rating: score, rating_date: date }
  end

  def query(sparql)
    if @client
      data = @client.get(ENDPOINT, query: sparql, format: "json")
      bindings = data.is_a?(Hash) && data.dig("results", "bindings")
      raise CatalogMetadataClient::Unavailable, "Wikidata: invalid source response" unless bindings.is_a?(Array)
      return bindings.map do |row|
        row.transform_values { |value| value.fetch("value") }
      end
    end

    uri = URI(ENDPOINT)
    uri.query = URI.encode_www_form(query: sparql, format: "json")
    request = Net::HTTP::Get.new(uri, "User-Agent" => WikipediaFilmSynopses::USER_AGENT, "Accept" => "application/sparql-results+json")
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 20) do |http|
      http.request(request)
    end
    raise Unavailable, "Wikidata devolvió HTTP #{response.code} al actualizar las fuentes." unless response.is_a?(Net::HTTPSuccess)

    JSON.parse(response.body).fetch("results").fetch("bindings").map do |row|
      row.transform_values { |value| value.fetch("value") }
    end
  end
end
