require "net/http"
require "timeout"
require_relative "protocol"

module MelotronCodexSaga
  # Query templates assembled from an exact canonical public identifier and
  # a closed relation vocabulary. The agent supplies neither SPARQL nor URLs.
  class ScreenResearchSources
    ENDPOINT = URI("https://query.wikidata.org/sparql").freeze
    WIKIPEDIA = URI("https://en.wikipedia.org/w/api.php").freeze
    IMDB = /\Att[0-9]{7,10}\z/
    QID = /\AQ[1-9][0-9]{0,14}\z/
    MBID = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/
    YOUTUBE = /\A[A-Za-z0-9_-]{11}\z/
    RELATIONS = %w[director subject franchise adaptation collaborator music video].freeze
    MAX_LOOKUPS = 5
    SCREEN_TYPES = { "Q11424" => "movie", "Q5398426" => "series", "Q24862" => "short", "Q93204" => "documentary" }.freeze
    MAX_CANDIDATES = 8

    class SourceFailure < Unavailable
      attr_reader :code, :http_status, :row_count
      def initialize(code, http_status: nil, row_count: nil)
        @code, @http_status, @row_count = code, http_status, row_count
        super(code.to_s)
      end
    end

    class Download
      def initialize(http: Net::HTTP)
        @http, @next_request = http, 0
      end
      def query(sparql)
        raise Unavailable unless sparql.is_a?(String) && sparql.bytesize <= 12 * 1024
        uri = ENDPOINT.dup
        uri.query = URI.encode_www_form(query: sparql, format: "json")
        get(uri, %w[application/sparql-results+json application/json])
      end

      def context(label)
        raise Unavailable unless label.is_a?(String) && label.bytesize.between?(1, 800) && !label.match?(/[<>\p{Cc}]/)
        uri = WIKIPEDIA.dup
        uri.query = URI.encode_www_form(action: "query", generator: "search", gsrsearch: label, gsrnamespace: 0,
          gsrlimit: 3, prop: "pageprops|extracts", ppprop: "wikibase_item", exintro: 1, explaintext: 1,
          exchars: 300, format: "json", formatversion: 2)
        get(uri, %w[application/json])
      end

      private

      def get(uri, content_types)
        wait = @next_request - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        sleep(wait) if wait.positive?
        @next_request = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 1.1
        Timeout.timeout(18, Timeout::Error) do
          client = @http.new(uri.host, uri.port, nil)
          client.use_ssl = true
          client.verify_mode = OpenSSL::SSL::VERIFY_PEER
          client.open_timeout = 4
          client.read_timeout = 8
          client.max_retries = 0
          client.start do |http|
            request = Net::HTTP::Get.new(uri, "User-Agent" => "Melotron/1.0 (https://github.com/gstn-caruso/melotron)",
              "Accept" => content_types.join(", "))
            http.request(request) do |response|
              cooldown = ProviderCooldown.from_response(uri.host == WIKIPEDIA.host ? "wikipedia" : "wikidata", response)
              raise cooldown if cooldown
              raise SourceFailure.new(:http_status, http_status: response.code.to_i) unless response.is_a?(Net::HTTPSuccess)
              raise SourceFailure.new(:invalid_content_type) unless content_types.include?(response.content_type)
              body = "".b
              response.read_body { |chunk| body << chunk; raise SourceFailure.new(:body_limit) if body.bytesize > 256 * 1024 }
              return JSON.parse(body)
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

    TYPES = { "movie" => %w[Q11424], "series" => %w[Q5398426], "episode" => %w[Q21191270],
      "video" => %w[Q11424 Q63412991], "album" => %w[Q482994], "saga" => %w[Q196600 Q24856] }.freeze

    def identity_property(id, kind)
      return "P345" if %w[movie series episode video].include?(kind) && IMDB.match?(id.to_s)
      return "P436" if kind == "album" && MBID.match?(id.to_s)
      return nil if kind == "saga" && QID.match?(id.to_s)
      raise Unavailable
    end

    def type_values(kind)
      TYPES.fetch(kind).map { |id| "wd:#{id}" }.join(" ")
    end

    def resolve(imdb, kind:)
      property = identity_property(imdb, kind)
      raise Unavailable unless property
      types = type_values(kind)
      data = rows(<<~SPARQL, limit: 3)
        SELECT DISTINCT ?seed ?seedLabel ?matchingType ?otherImdb WHERE {
          ?seed wdt:#{property} #{imdb.to_json}.
          OPTIONAL { VALUES ?expectedType { #{types} } ?seed wdt:P31/wdt:P279* ?expectedType. BIND("yes" AS ?matchingType) }
          OPTIONAL { ?seed wdt:#{property} ?otherImdb. FILTER(?otherImdb != #{imdb.to_json}) }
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
      raise Unavailable unless QID.match?(seed.to_s) && RELATIONS.include?(relation)
      property = identity_property(imdb, kind)
      raise Unavailable if kind == "saga" && seed != imdb
      type = type_values(kind)
      guard = "VALUES ?expectedType { #{type} } ?seed wdt:P31/wdt:P279* ?expectedType."
      if property
        guard += <<~SPARQL
          ?seed wdt:#{property} #{imdb.to_json}.
          FILTER NOT EXISTS { ?seed wdt:#{property} ?otherSeedImdb. FILTER(?otherSeedImdb != #{imdb.to_json}) }
          FILTER NOT EXISTS { ?duplicateSeed wdt:#{property} #{imdb.to_json}. FILTER(?duplicateSeed != ?seed) }
        SPARQL
      end
      labels = []
      candidates = related_rows(seed, relation, guard: guard, labels: labels, seed_kind: kind)
      raise SourceFailure.new(:empty_or_invalid_identity) if labels.empty?
      raise SourceFailure.new(:ambiguous_identity_label) unless labels.uniq.one? && text?(labels.first, 200)
      [{ "qid" => seed, "name" => labels.first }, candidates]
    rescue SourceFailure => error
      report(:discover_verified, error)
      raise
    end

    # Wikipedia is context, never inferred relationship evidence. Search is
    # derived exclusively from a verified source label and the result must
    # identify the same QID. Only a short attributed excerpt enters the turn.
    def context(qid, label)
      raise Unavailable unless QID.match?(qid.to_s) && text?(label, 200)
      response = @download.context(label)
      pages = response.dig("query", "pages") if response.is_a?(Hash)
      return nil if pages.nil?
      raise SourceFailure.new(:invalid_context) unless pages.is_a?(Array) && pages.size <= 3 && pages.all? { |page| page.is_a?(Hash) }
      matches = pages.select { |page| page.dig("pageprops", "wikibase_item") == qid && page["ns"] == 0 }
      return nil unless matches.one?
      page = matches.first
      id, title, extract = page.values_at("pageid", "title", "extract")
      return nil unless id.is_a?(Integer) && id.positive? && text?(title, 200) && extract.is_a?(String)
      excerpt = extract.gsub(/\s+/, " ").strip.each_char.take(300).join
      return nil unless text?(excerpt, 300)
      { "qid" => qid, "title" => title, "context" => excerpt, "source" => "https://en.wikipedia.org/?curid=#{id}",
        "attribution" => "Wikipedia contributors (CC BY-SA)" }
    rescue SourceFailure => error
      report(:wikipedia_context, error)
      raise
    end

    private

    def related_rows(seed, relation, guard: nil, labels: nil, seed_kind: nil)
      if %w[director subject franchise adaptation collaborator].include?(relation)
        screen_rows(seed, relation, guard: guard, labels: labels, seed_kind: seed_kind)
      else
        ancillary_rows(seed, relation, guard: guard, labels: labels, seed_kind: seed_kind)
      end
    end

    def report(phase, error)
      # Fixed vocabulary and status only. No URI, provider body, seed, prompt
      # or exception message is emitted to the journal.
      warn JSON.generate(event: "screen_research_source_failure", phase: phase, code: error.code,
        http_status: error.http_status, row_count: error.row_count)
    end

    def screen_rows(seed, relation, guard: nil, labels: nil, seed_kind: nil)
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
      if seed_kind == "saga" && relation == "franchise"
        pattern = <<~SPARQL
          { ?candidate wdt:P8345 ?seed. } UNION { ?candidate wdt:P179 ?seed. }
          BIND(?seed AS ?value)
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

    def ancillary_rows(seed, relation, guard: nil, labels: nil, seed_kind: nil)
      pattern = if relation == "music" && seed_kind == "album"
        <<~SPARQL
          { ?seed wdt:P175 ?candidate. ?candidate wdt:P434 ?externalId.
            BIND("artist" AS ?kind) BIND("performer" AS ?relationship) BIND(?candidate AS ?value)
            FILTER NOT EXISTS { ?candidate wdt:P434 ?other. FILTER(?other != ?externalId) } }
          UNION { ?seed wdt:P175 ?value. ?candidate wdt:P175 ?value; wdt:P436 ?externalId; wdt:P31/wdt:P279* wd:Q482994.
            BIND("album" AS ?kind) BIND("shared_performer" AS ?relationship)
            FILTER NOT EXISTS { ?candidate wdt:P436 ?other. FILTER(?other != ?externalId) } }
        SPARQL
      elsif relation == "music"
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
        SELECT DISTINCT #{guard ? "?seedLabel" : ""} ?candidate ?candidateLabel ?kind ?relationship ?externalId ?value ?valueLabel WHERE {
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
        expected = { "artist" => [%w[composer performer], MBID], "album" => [%w[soundtrack shared_performer], MBID],
          "music" => [%w[soundtrack], MBID], "web_video" => [%w[video_about], YOUTUBE] }[kind]
        next unless expected && expected.first.include?(relationship) && expected.last.match?(external_id.to_s) && text?(row["candidateLabel"], 200)
        next unless relation == "music" ? %w[artist album music].include?(kind) : kind == "web_video"
        value, label = relationship == "shared_performer" ? [qid(row["value"]), row["valueLabel"]] : [id, row["candidateLabel"]]
        next unless value && text?(label, 160)
        { "qid" => id, "kind" => kind, "title" => row["candidateLabel"], "external_id" => external_id,
          "evidence" => [{ "relation" => relationship, "value_id" => value, "label" => label }] }
      end.group_by { |row| [row["kind"], row["external_id"]] }.values.filter_map { |rows| rows.first if rows.one? }.first(MAX_CANDIDATES)
    end

    def rows(query, limit:)
      response = @download.query(query)
      raise SourceFailure.new(:invalid_response_type) unless response.is_a?(Hash)
      results = response["results"]
      raise SourceFailure.new(:invalid_results_envelope) unless results.is_a?(Hash) && results.key?("bindings")
      data = results["bindings"]
      raise SourceFailure.new(:invalid_bindings_type) unless data.is_a?(Array)
      raise SourceFailure.new(:bindings_limit, row_count: data.size) if data.size > limit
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
