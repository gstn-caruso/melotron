require "net/http"

class LocalWeeklyModel
  class Unavailable < StandardError; end

  MODEL_ENDPOINT = URI("http://127.0.0.1:11434/api/generate")

  def self.configured_name
    ENV.fetch("MELOTRON_OLLAMA_MODEL", "qwen3.5:4b").strip
  end

  def initialize(name: self.class.configured_name)
    @name = name
  end

  def enabled?
    @name.present?
  end

  def generate(prompt:, schema:, seed:)
    model = @name
    if model.match?(/(?:-cloud\b|:cloud\b)/i)
      raise Unavailable, "El modelo configurado tiene que ejecutarse localmente."
    end
    uri = MODEL_ENDPOINT
    request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
    request.body = { model: model, prompt: prompt, stream: false, think: false, format: schema,
      options: { temperature: 0.55, seed: seed, num_predict: 600, num_ctx: 4096 } }.to_json
    http = Net::HTTP.new(uri.host, uri.port, nil)
    http.open_timeout = 3
    http.read_timeout = 180
    response = http.request(request)
    raise Unavailable, "Ollama respondió con HTTP #{response.code}." unless response.is_a?(Net::HTTPSuccess)

    payload = JSON.parse(response.body)
    result = JSON.parse(payload.fetch("response"))
    raise Unavailable, "Ollama no devolvió estantes válidos." unless result.is_a?(Hash)

    result
  rescue Timeout::Error, SocketError, SystemCallError, IOError, JSON::ParserError, KeyError, TypeError => error
    raise Unavailable, "#{error.class} al consultar el modelo local."
  end
end
