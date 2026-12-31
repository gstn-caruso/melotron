require "net/http"
require "json"
require "timeout"

class StremioTransport
  class Unavailable < StandardError; end
  MAX_BYTES = 512.kilobytes

  def public_origin?(origin)
    uri = StremioEndpoint.parse(origin)
    uri && Timeout.timeout(3) { StremioEndpoint.public_addresses(uri.host).present? }
  rescue Timeout::Error, Resolv::ResolvError
    false
  end

  def get(uri)
    Timeout.timeout(6) do
      addresses = StremioEndpoint.public_addresses(uri.host)
      raise Unavailable unless addresses

      http = Net::HTTP.new(uri.host, uri.port, nil)
      http.ipaddr = addresses.first
      http.use_ssl = true
      http.open_timeout = 2
      http.read_timeout = 2
      http.max_retries = 0
      body = +""
      http.start do |connection|
        connection.request(Net::HTTP::Get.new(uri, "Accept" => "application/json", "Accept-Encoding" => "identity")) do |response|
          raise Unavailable unless response.is_a?(Net::HTTPSuccess)
          response.read_body do |chunk|
            body << chunk
            raise Unavailable if body.bytesize > MAX_BYTES
          end
        end
      end
      result = JSON.parse(body)
      raise Unavailable unless result.is_a?(Hash)

      result
    end
  rescue Timeout::Error, IOError, SystemCallError, SocketError, Resolv::ResolvError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse, JSON::ParserError
    raise Unavailable
  end
end
