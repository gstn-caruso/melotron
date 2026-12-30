require "net/http"
require "timeout"
require_relative "protocol"

module MelotronCodexSaga
  # Query templates assembled from an exact canonical public identifier and
  # a closed relation vocabulary. The agent supplies neither SPARQL nor URLs.
  class ScreenResearchSources
    ENDPOINT = URI("https://query.wikidata.org/sparql").freeze
    IMDB = /\Att[0-9]{7,10}\z/
    QID = /\AQ[1-9][0-9]{0,14}\z/
    MBID = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/
    YOUTUBE = /\A[A-Za-z0-9_-]{11}\z/
    RELATIONS = %w[director subject franchise adaptation collaborator music video].freeze
    MAX_LOOKUPS = 5
    SCREEN_TYPES = { "Q11424" => "movie", "Q5398426" => "series", "Q24862" => "short", "Q93204" => "documentary" }.freeze
    MAX_CANDIDATES = 8

    class SourceFailure < Unavailable
      attr_reader :code, :http_status
      def initialize(code, http_status: nil)
        @code, @http_status = code, http_status
        super(code.to_s)
      end
    end

    class Download
      def initialize = @next_request = 0
      def query(sparql)
        raise Unavailable unless sparql.is_a?(String) && sparql.bytesize <= 12 * 1024
        wait = @next_request - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        sleep(wait) if wait.positive?
        @next_request = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 1.1
        uri = ENDPOINT.dup
        uri.query = URI.encode_www_form(query: sparql, format: "json")
        Timeout.timeout(18, Timeout::Error) do
          client = Net::HTTP.new(uri.host, uri.port, nil)
          client.use_ssl = true
          client.verify_mode = OpenSSL::SSL::VERIFY_PEER
          client.open_timeout = 4
          client.read_timeout = 8
          client.max_retries = 0
          client.start do |http|
            request = Net::HTTP::Get.new(uri, "User-Agent" => "Melotron/1.0 (https://github.com/gstn-caruso/melotron)",
              "Accept" => "application/sparql-results+json")
            http.request(request) do |response|
              raise SourceFailure.new(:http_status, http_status: response.code.to_i) unless response.is_a?(Net::HTTPSuccess)
              raise SourceFailure.new(:invalid_content_type) unless %w[application/sparql-results+json application/json].include?(response.content_type)
              body = "".b
              response.read_body { |chunk| body << chunk; raise SourceFailure.new(:body_limit) if body.bytesize > 256 * 1024 }
              JSON.parse(body)
            end
          end
        end
      rescue Timeout::Error
        raise SourceFailure.new(:timeout)
      rescue JSON::ParserError
        raise SourceFailure.new(:invalid_json)
      rescue SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError
        raise SourceFailure.new(:network_error)
      end
    end

    def initialize(download = Download.new)
      @download = download
    end

    def resolve(imdb, kind:)
      raise Unavailable unless IMDB.match?(imdb.to_s) && %w[movie series].include?(kind)
      type = kind == "movie" ? "Q11424" : "Q5398426"
      data = rows(<<~SPARQL, limit: 3)
        SELECT DISTINCT ?seed ?seedLabel ?matchingType ?otherImdb WHERE {
          ?seed wdt:P345 #{imdb.to_json}.
          OPTIONAL { ?seed wdt:P31/wdt:P279* wd:#{type}. BIND("yes" AS ?matchingType) }
          OPTIONAL { ?seed wdt:P345 ?otherImdb. FILTER(?otherImdb != #{imdb.to_json}) }
          SERVICE wikibase:label { bd:serviceParam wikibase:language "es,en,mul". }
        } LIMIT 3
      SPARQL
      identities = data.filter_map { |row| qid(row["seed"]) }.uniq
      raise SourceFailure.new(:empty_identity) if data.empty?
      raise SourceFailure.new(:ambiguous_identity) unless identities.one? && data.all? { |row| qid(row["seed"]) == identities.first && row["matchingType"] == "yes" && row["otherImdb"].nil? }
      name = data.map { |row| row["seedLabel"] }.uniq
      raise SourceFailure.new(:invalid_identity_label) unless name.one? && text?(name.first, 200)
      { "qid" => identities.first, "name" => name.first }
    rescue SourceFailure => error
      report(:resolve, error)
      raise
    end

    def discover(seed, relation:)
      raise Unavailable unless QID.match?(seed.to_s) && RELATIONS.include?(relation)
      related_rows(seed, relation)
    rescue SourceFailure => error
      report(:discover, error)
      raise
    end

    # Reconfirm the persisted public identity in the same query as related
    # evidence. OPTIONAL retains the seed row even when no candidate exists.
    def discover_verified(seed, imdb:, kind:, relation:)
      raise Unavailable unless QID.match?(seed.to_s) && IMDB.match?(imdb.to_s) &&
        %w[movie series].include?(kind) && RELATIONS.include?(relation)
      type = kind == "movie" ? "Q11424" : "Q5398426"
      guard = <<~SPARQL
        ?seed wdt:P345 #{imdb.to_json}; wdt:P31/wdt:P279* wd:#{type}.
        FILTER NOT EXISTS { ?seed wdt:P345 ?otherSeedImdb. FILTER(?otherSeedImdb != #{imdb.to_json}) }
        FILTER NOT EXISTS { ?duplicateSeed wdt:P345 #{imdb.to_json}. FILTER(?duplicateSeed != ?seed) }
      SPARQL
      labels = []
      candidates = related_rows(seed, relation, guard: guard, labels: labels)
      raise SourceFailure.new(:empty_or_invalid_identity) if labels.empty?
      raise SourceFailure.new(:ambiguous_identity_label) unless labels.uniq.one? && text?(labels.first, 200)
      [{ "qid" => seed, "name" => labels.first }, candidates]
    rescue SourceFailure => error
      report(:discover_verified, error)
      raise
    end

    private

    def related_rows(seed, relation, guard: nil, labels: nil)
      if %w[director subject franchise adaptation collaborator].include?(relation)
        screen_rows(seed, relation, guard: guard, labels: labels)
      else
        ancillary_rows(seed, relation, guard: guard, labels: labels)
      end
    end

    def report(phase, error)
      # Fixed vocabulary and status only. No URI, provider body, seed, prompt
      # or exception message is emitted to the journal.
      warn JSON.generate(event: "screen_research_source_failure", phase: phase, code: error.code,
        http_status: error.http_status)
    end

    def screen_rows(seed, relation, guard: nil, labels: nil)
      pattern = case relation
      when "director" then "?seed wdt:P57 ?value. ?candidate wdt:P57 ?value."
      when "subject" then "?seed wdt:P921 ?value. ?candidate wdt:P921 ?value."
      when "adaptation" then "?seed wdt:P144 ?value. ?candidate wdt:P144 ?value."
      when "collaborator" then <<~SPARQL
          VALUES (?credit ?role) { (wdt:P58 "screenwriter") (wdt:P344 "cinematographer") (wdt:P161 "cast") }
          ?seed ?credit ?value. ?candidate ?credit ?value.
        SPARQL
      when "franchise" then <<~SPARQL
          { ?seed wdt:P8345 ?value. ?candidate wdt:P8345 ?value. ?value wdt:P31 wd:Q196600. }
          UNION { ?seed wdt:P179 ?value. ?candidate wdt:P179 ?value. ?value wdt:P31 wd:Q24856. }
        SPARQL
      end
      data = rows(<<~SPARQL, limit: 60)
        SELECT DISTINCT #{guard ? "?seedLabel" : ""} ?candidate ?candidateLabel ?class ?imdb ?year ?value ?valueLabel ?role WHERE {
          VALUES ?seed { wd:#{seed} }
          #{guard}
          #{guard ? "OPTIONAL {" : ""}
          #{pattern}
          FILTER(?candidate != ?seed)
          ?candidate wdt:P345 ?imdb.
          FILTER(REGEX(?imdb, "^tt[0-9]{7,10}$"))
          FILTER NOT EXISTS { ?candidate wdt:P345 ?otherImdb. FILTER(?otherImdb != ?imdb) }
          FILTER NOT EXISTS { ?duplicate wdt:P345 ?imdb. FILTER(?duplicate != ?candidate) }
          VALUES ?class { wd:Q11424 wd:Q5398426 wd:Q24862 wd:Q93204 }
          { ?candidate wdt:P31 ?class. }
          UNION { ?candidate wdt:P31 wd:Q11424; wdt:P136 ?class. FILTER(?class IN (wd:Q24862, wd:Q93204)) }
          OPTIONAL { ?candidate wdt:P577 ?published. BIND(YEAR(?published) AS ?year) }
          #{guard ? "}" : ""}
          SERVICE wikibase:label { bd:serviceParam wikibase:language "es,en,mul". }
        } LIMIT 60
      SPARQL
      labels.concat(data.map { |row| row["seedLabel"] }) if labels
      grouped = data.group_by { |row| qid(row["candidate"]) }
      grouped.filter_map do |id, matches|
        next unless id && id != seed
        imdbs = matches.map { |row| row["imdb"] }.uniq
        labels = matches.map { |row| row["candidateLabel"] }.uniq
        types = matches.filter_map { |row| SCREEN_TYPES[qid(row["class"])] }.uniq
        next unless imdbs.one? && IMDB.match?(imdbs.first.to_s) && labels.one? && text?(labels.first, 200) && types.any?
        next if types.include?("series") && types.size > 1 || types.include?("short") && types.include?("documentary")
        kind = %w[short documentary series movie].find { |type| types.include?(type) }
        years = matches.filter_map { |row| year(row["year"]) }.uniq
        evidence = matches.filter_map do |row|
          value = qid(row["value"])
          role = relation == "collaborator" ? row["role"] : relation
          next if relation == "collaborator" && !%w[screenwriter cinematographer cast].include?(role)
          { "relation" => role, "value_id" => value, "label" => row["valueLabel"] } if value && text?(row["valueLabel"], 160)
        end.uniq.first(4)
        next if evidence.empty?
        { "qid" => id, "kind" => kind, "title" => labels.first, "imdb_id" => imdbs.first,
          "year" => (years.first if years.one?), "evidence" => evidence }
      end.group_by { |row| row["imdb_id"] }.values.filter_map { |rows| rows.first if rows.one? }.first(MAX_CANDIDATES)
    end

    def ancillary_rows(seed, relation, guard: nil, labels: nil)
      pattern = if relation == "music"
        <<~SPARQL
          { ?seed wdt:P86 ?candidate. ?candidate wdt:P434 ?externalId.
            BIND("artist" AS ?kind) BIND("composer" AS ?relationship)
            FILTER NOT EXISTS { ?candidate wdt:P434 ?other. FILTER(?other != ?externalId) } }
          UNION { ?seed wdt:P406 ?candidate. ?candidate wdt:P436 ?externalId.
            BIND(IF(EXISTS { ?candidate wdt:P31 wd:Q482994 }, "album", "music") AS ?kind) BIND("soundtrack" AS ?relationship)
            FILTER NOT EXISTS { ?candidate wdt:P436 ?other. FILTER(?other != ?externalId) } }
        SPARQL
      else
        <<~SPARQL
          ?candidate wdt:P31 wd:Q63412991; wdt:P921 ?seed; wdt:P1651 ?externalId.
          FILTER NOT EXISTS { ?candidate wdt:P1651 ?other. FILTER(?other != ?externalId) }
          BIND("web_video" AS ?kind) BIND("video_about" AS ?relationship)
        SPARQL
      end
      data = rows(<<~SPARQL, limit: 30)
        SELECT DISTINCT #{guard ? "?seedLabel" : ""} ?candidate ?candidateLabel ?kind ?relationship ?externalId WHERE {
          VALUES ?seed { wd:#{seed} }
          #{guard}
          #{guard ? "OPTIONAL {" : ""}
          #{pattern}
          FILTER(?candidate != ?seed)
          #{guard ? "}" : ""}
          SERVICE wikibase:label { bd:serviceParam wikibase:language "es,en,mul". }
        } LIMIT 30
      SPARQL
      labels.concat(data.map { |row| row["seedLabel"] }) if labels
      data.group_by { |row| qid(row["candidate"]) }.filter_map do |id, matches|
        next unless id && id != seed && matches.one?
        row = matches.first
        kind, relationship, external_id = row.values_at("kind", "relationship", "externalId")
        expected = { "artist" => ["composer", MBID], "album" => ["soundtrack", MBID], "music" => ["soundtrack", MBID], "web_video" => ["video_about", YOUTUBE] }[kind]
        next unless expected && expected.first == relationship && expected.last.match?(external_id.to_s) && text?(row["candidateLabel"], 200)
        next unless relation == "music" ? %w[artist album music].include?(kind) : kind == "web_video"
        { "qid" => id, "kind" => kind, "title" => row["candidateLabel"], "external_id" => external_id,
          "evidence" => [{ "relation" => relationship, "value_id" => id, "label" => row["candidateLabel"] }] }
      end.group_by { |row| [row["kind"], row["external_id"]] }.values.filter_map { |rows| rows.first if rows.one? }.first(MAX_CANDIDATES)
    end

    def rows(query, limit:)
      response = @download.query(query)
      data = response.dig("results", "bindings") if response.is_a?(Hash)
      raise SourceFailure.new(:invalid_bindings) unless data.is_a?(Array) && data.size <= limit
      data.map do |row|
        raise SourceFailure.new(:invalid_binding) unless row.is_a?(Hash) && row.values.all? { |field| field.is_a?(Hash) && field["value"].is_a?(String) }
        row.transform_values { |field| field.fetch("value") }
      end
    end
    def qid(value) = value.to_s[%r{\Ahttps?://www\.wikidata\.org/entity/(Q[1-9][0-9]{0,14})\z}, 1]
    def text?(value, limit) = Protocol.bounded_text?(value, limit) && !value.match?(/[<>\p{Cc}]/) && !QID.match?(value)
    def year(value)
      value.to_i if value.to_s.match?(/\A[12][0-9]{3}\z/)
    end
  end
end
