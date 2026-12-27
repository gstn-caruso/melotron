require "net/http"

class ProfileSourceDownload
  def call(uri)
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 8) do |http|
      request = Net::HTTP::Get.new(uri)
      request["User-Agent"] = "Melotron/1.0"
      buffer = +""
      http.request(request) do |response|
        raise ProfileSourceError, I18n.t("messages.consult_failed", host: uri.host) unless response.is_a?(Net::HTTPSuccess)

        response.read_body do |chunk|
          buffer << chunk
          raise ProfileSourceError, I18n.t("messages.response_too_large", host: uri.host) if buffer.bytesize > 2.megabytes
        end
      end
      buffer
    end
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError
    raise ProfileSourceError, I18n.t("messages.connection_failed", host: uri.host)
  end
end
