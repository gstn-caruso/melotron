require "net/http"
require "timeout"
require_relative "protocol"

module MelotronCodexSaga
  # Fixed public JSON endpoints only. The caller cannot supply a host, free
  # query, credentials, redirect or request body.
  class MusicResearchSources
    MBID = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/
    MAX_BODY = 256 * 1024
    MAX_ARTISTS = 5

    class Download
      def initialize(http: Net::HTTP)
        @http, @next_request = http, 0
      end

      def get(url, **parameters)
        uri = URI(url)
        raise Unavailable unless uri.is_a?(URI::HTTPS) && %w[musicbrainz.org api.listenbrainz.org].include?(uri.host) &&
          uri.port == 443 && uri.userinfo.nil? && uri.query.nil? && uri.fragment.nil? && allowed_request?(uri, parameters)
        wait = @next_request - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        sleep(wait) if wait.positive?
        @next_request = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 1.1
        uri.query = URI.encode_www_form(parameters)
        Timeout.timeout(15, Unavailable) do
          client = @http.new(uri.host, uri.port, nil)
          client.use_ssl = true
          client.verify_mode = OpenSSL::SSL::VERIFY_PEER
          client.open_timeout = 4
          client.read_timeout = 6
          client.max_retries = 0
          client.start do |http|
            request = Net::HTTP::Get.new(uri, "Accept" => "application/json", "User-Agent" => "Melotron/1.0 (https://github.com/gstn-caruso/melotron)")
            http.request(request) do |response|
              cooldown = ProviderCooldown.from_response(uri.host == "musicbrainz.org" ? "musicbrainz" : "listenbrainz", response)
              raise cooldown if cooldown
              raise Unavailable unless response.is_a?(Net::HTTPSuccess) && response.content_type == "application/json"
              body = "".b
              response.read_body do |chunk|
                body << chunk
                raise Unavailable if body.bytesize > MAX_BODY
              end
              data = JSON.parse(body)
              if uri.host == "musicbrainz.org" && data.is_a?(Hash) && data["error"].to_s.match?(/currently busy/i)
                raise ProviderCooldown.new("musicbrainz", 3600)
              end
              return data
            end
          end
        end
      rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, JSON::ParserError, URI::InvalidURIError
        raise Unavailable
      end
      private

      def allowed_request?(uri, parameters)
        id = uri.path.split("/").last
        return false unless MBID.match?(id.to_s)
        if uri.host == "api.listenbrainz.org"
          uri.path == "/1/lb-radio/artist/#{id}" &&
            parameters == { mode: "medium", max_similar_artists: MAX_ARTISTS, max_recordings_per_artist: 1 }
        else
          uri.path == "/ws/2/artist/#{id}" && parameters == { fmt: "json", inc: "genres+artist-rels" }
        end
      end
    end

    def initialize(download = Download.new)
      @download = download
    end

    def similar(seed)
      raise Unavailable unless uuid?(seed)
      data = @download.get("https://api.listenbrainz.org/1/lb-radio/artist/#{seed}",
        mode: "medium", max_similar_artists: MAX_ARTISTS, max_recordings_per_artist: 1)
      raise Unavailable unless data.is_a?(Hash) && data.size <= MAX_ARTISTS * 2 + 1
      result = data.filter_map do |artist_id, rows|
        raise Unavailable unless uuid?(artist_id) && rows.is_a?(Array) && rows.size <= 2
        next if artist_id == seed || rows.empty?
        row = rows.first
        raise Unavailable unless row.is_a?(Hash) && uuid?(row["recording_mbid"]) && row["similar_artist_mbid"] == artist_id &&
          text?(row["similar_artist_name"], 160) && count?(row["total_listen_count"])
        { "artist_id" => artist_id, "name" => row["similar_artist_name"], "relation" => "listenbrainz_similar_artist",
          "seed_artist_id" => seed, "sample_recording_id" => row["recording_mbid"], "sample_recording_listens" => row["total_listen_count"] }
      end
      result.first(MAX_ARTISTS)
    end

    # Only normalized public metadata: genres and exact MusicBrainz artist
    # relationships. Raw biographies, HTML, instructions and URLs aren't returned.
    def artist(id)
      raise Unavailable unless uuid?(id)
      data = @download.get("https://musicbrainz.org/ws/2/artist/#{id}", fmt: "json", inc: "genres+artist-rels")
      raise Unavailable unless data.is_a?(Hash) && data["id"] == id && text?(data["name"], 160)
      genres = Array(data["genres"]).filter_map do |genre|
        genre["name"] if genre.is_a?(Hash) && text?(genre["name"], 60) && count?(genre["count"]) && genre["count"].positive?
      end.uniq.first(12)
      relations = Array(data["relations"]).filter_map do |relation|
        next unless relation.is_a?(Hash) && relation["target-type"] == "artist" && text?(relation["type"], 80)
        artist = relation["artist"]
        next unless artist.is_a?(Hash) && uuid?(artist["id"]) && text?(artist["name"], 160)
        { "artist_id" => artist.fetch("id"), "name" => artist.fetch("name"), "type" => relation.fetch("type") }
      end.uniq.first(50)
      { "artist_id" => id, "name" => data.fetch("name"), "genres" => genres, "relations" => relations }
    end

    private

    def uuid?(value) = value.is_a?(String) && MBID.match?(value)
    def text?(value, length) = Protocol.bounded_text?(value, length) && !value.match?(/[<>\p{Cc}]/)
    def count?(value) = value.is_a?(Integer) && value.between?(0, 10**12)
  end
end
