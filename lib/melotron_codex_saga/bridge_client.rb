require "socket"
require "timeout"
require_relative "protocol"

module MelotronCodexSaga
  class BridgeClient
    TIMEOUT = 300

    def initialize(path:, timeout: TIMEOUT)
      @path = path
      @timeout = timeout
    end

    def generate(envelope)
      Timeout.timeout(@timeout, Unavailable) do
        raise Unavailable unless @path.is_a?(String) && @path.start_with?("/")
        socket = UNIXSocket.new(@path)
        socket.write(JSON.generate(envelope) + "\n")
        response = Protocol.read_line(socket, Protocol::MAX_RESPONSE)
        if Protocol.exact_keys?(response, %w[error group seconds]) && response["error"] == "provider_cooldown"
          raise ProviderCooldown.new(response["group"], response["seconds"])
        end
        raise Unavailable unless Protocol.exact_keys?(response, %w[result])
        response.fetch("result")
      ensure
        socket&.close
      end
    rescue IOError, SystemCallError, Timeout::Error, JSON::GeneratorError
      raise Unavailable
    end
  end
end
