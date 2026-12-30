require "socket"
require "timeout"
require_relative "protocol"
require_relative "entity_research_telemetry"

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
        if Protocol.exact_keys?(response, %w[error attempt uncertain cooldown]) && response["error"] == "entity_research_failed"
          cooldown = response["cooldown"]
          raise Unavailable if cooldown && !Protocol.exact_keys?(cooldown, %w[group seconds])
          cooldown = ProviderCooldown.new(cooldown["group"], cooldown["seconds"]) if cooldown
          raise EntityResearchFailure.new(response["attempt"], uncertain: response["uncertain"], cooldown: cooldown)
        end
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
