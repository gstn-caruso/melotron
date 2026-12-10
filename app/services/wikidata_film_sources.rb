require "net/http"

class WikidataFilmSources
  class Unavailable < StandardError; end

  ENDPOINT = "https://query.wikidata.org/sparql".freeze
  ENTITY = %r{\Ahttps?://www\.wikidata\.org/entity/(Q\d+)\z}
  ROTTEN_TOMATOES_ID = %r{\Am/[a-z0-9_]+\z}
  LETTERBOXD_ID = /\A[a-z0-9_:-]+\z/

  def initialize(source = MediaSource.new)
    @films = MediaItem.in_source(source).where(kind: "movie").includes(:imdb_title_match)
  end

  def refresh
    @films.to_a.each_slice(25).sum do |batch|
      films = batch.filter_map do |film|
        identifier = lookup_identifier(film)
        [film, identifier] if identifier
      end
      next 0 if films.empty?

      matches = lookup(films)
      records = films.flat_map do |film, _identifier|
        sources_for(film, matches.fetch(film.id.to_s, []))
      end
      FilmSource.upsert_all(records, unique_by: [:media_item_id, :provider, :origin]) if records.present?
      records.map { |record| record.fetch(:media_item_id) }.uniq.size
    end
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, JSON::ParserError => error
    raise Unavailable, "No se pudieron actualizar las fuentes de Wikidata (#{error.class})."
  end

  private

  def lookup_identifier(film)
    imdb_id = film.imdb_id || film.official_imdb_match&.imdb_id
    return %("#{imdb_id}") if ImdbItems::ID.match?(imdb_id.to_s)

    data = film.wikipedia_synopses
    return unless data["identity"] == film.imdb_identity

    synopsis = data.fetch("translations").values.first
    return unless synopsis && I18n.available_locales.map(&:to_s).include?(synopsis["language"])

    article = URI.encode_www_form_component(synopsis.fetch("article").tr(" ", "_"))
    "<https://#{synopsis.fetch('language')}.wikipedia.org/wiki/#{article}>"
  end

  def lookup(films)
    identifiers = films.map { |film, identifier| "(#{film.id} #{identifier})" }.join(" ")
    sparql = <<~SPARQL
      SELECT DISTINCT ?localId ?film ?rottenTomatoes ?letterboxd ?provider ?score ?method ?date WHERE {
        VALUES (?localId ?identifier) { #{identifiers} }
        { ?film wdt:P345 ?identifier. } UNION { ?identifier schema:about ?film. }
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
    if rotten_id.one? && ROTTEN_TOMATOES_ID.match?(rotten_id.first)
      rating = latest_rating(matches, "Q105584") do |row|
        row["score"].to_s[/\A(100|[0-9]{1,2})%\z/, 1]&.to_i if row["method"].to_s[ENTITY, 1] == "Q108403393"
      end
      sources << source_row(film, "rotten_tomatoes", "https://www.rottentomatoes.com/#{rotten_id.first}", entity, rating)
    end
    if letterboxd_id.one? && LETTERBOXD_ID.match?(letterboxd_id.first)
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
    { media_item_id: film.id, media_identity: film.imdb_identity, provider: provider, origin: "wikidata",
      url: url, origin_url: "https://www.wikidata.org/wiki/#{entity}", rating: score, rating_date: date }
  end

  def query(sparql)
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
