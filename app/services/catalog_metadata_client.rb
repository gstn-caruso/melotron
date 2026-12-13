require "net/http"

class CatalogMetadataClient
  class Unavailable < StandardError; end
  class Moved < Unavailable
    attr_reader :location

    def initialize(message, location)
      super(message)
      @location = location
    end
  end

  def get(url, **parameters)
    uri = URI(url)
    uri.query = URI.encode_www_form(parameters) if parameters.present?
    request = Net::HTTP::Get.new(uri, "User-Agent" => WikipediaFilmSynopses::USER_AGENT, "Accept" => "application/json")
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 18, max_retries: 0) do |http|
      http.request(request) do |response|
        return nil if response.code == "404"
        if response.code == "301"
          raise Moved.new("#{uri.host}: HTTP 301", response["location"])
        end
        raise Unavailable, "#{uri.host}: HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

        body = "".b
        response.read_body do |chunk|
          body << chunk
          raise Unavailable, "#{uri.host}: respuesta demasiado grande" if body.bytesize > 8.megabytes
        end
        return JSON.parse(body)
      end
    end
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, JSON::ParserError => error
    raise Unavailable, "#{uri.host}: #{error.class}"
  end
end
