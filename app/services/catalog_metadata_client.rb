require "net/http"

class CatalogMetadataClient
  USER_AGENT = "Melotron/0.1 (https://github.com/gstn-caruso/melotron)".freeze

  class Unavailable < StandardError
    attr_reader :status, :location, :retry_after

    def initialize(message, status: nil, location: nil, retry_after: nil)
      super(message)
      @status = status
      @location = location
      @retry_after = retry_after
    end
  end

  class Moved < Unavailable
    def initialize(message, location)
      super(message, status: 301, location: location)
    end
  end

  def initialize(http: Net::HTTP)
    @http = http
  end

  def get(url, **parameters)
    fetch(url, parameters: parameters, image: false)
  end

  def get_image(url)
    raise Unavailable, "Unsupported image URL" unless CommonsThumbnail.valid?(url)
    fetch(url, parameters: {}, image: true)
  end

  def get_unscaled_image(image)
    raise Unavailable, "Unsupported unscaled portrait" unless image.is_a?(CommonsUnscaledImage) && image.valid?

    fetch(image.url, parameters: {}, image: true, expected_image: image)
  end

  private

  def fetch(url, parameters:, image:, expected_image: nil)
    uri = URI(url)
    uri.query = URI.encode_www_form(parameters) if parameters.present?
    request = Net::HTTP::Get.new(uri, "User-Agent" => USER_AGENT, "Accept" => (image ? "image/jpeg,image/png" : "application/json"))
    @http.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 18, max_retries: 0) do |http|
      http.request(request) do |response|
        return nil if response.code == "404"
        if response.code == "301"
          raise Moved.new("#{uri.host}: HTTP 301", response["location"])
        end
        unless response.is_a?(Net::HTTPSuccess)
          raise Unavailable.new("#{uri.host}: HTTP #{response.code}", status: response.code.to_i, location: response["location"], retry_after: response["Retry-After"])
        end

        mime = response["content-type"].to_s.split(";").first
        if image && (!%w[image/jpeg image/png].include?(mime) || (expected_image && mime != expected_image.mime))
          raise Unavailable, "Unsupported portrait type"
        end
        body = "".b
        response.read_body do |chunk|
          body << chunk
          limit = expected_image&.size || (image ? CatalogPersonProfile::MAX_BYTES : 8.megabytes)
          raise Unavailable, "#{uri.host}: respuesta demasiado grande" if body.bytesize > limit
        end
        raise Unavailable, "Unscaled portrait size mismatch" if expected_image && body.bytesize != expected_image.size
        return image ? body : JSON.parse(body)
      end
    end
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, JSON::ParserError => error
    raise Unavailable, "#{uri.host}: #{error.class}"
  end
end
