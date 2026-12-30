require_relative "protocol"

module MelotronCodexSaga
  # Neither a model nor a browser can create candidates, identity, or reasons.
  # A low-effort tool-free turn may only select existing bounded evidence.
  module DirectorRelationsProtocol
    MODEL = "gpt-6.2-sol"
    EFFORT = "low"
    MAX_CANDIDATES = 24
    LIMIT = 5
    VERSION = 1
    SCHEMA = {
      "type" => "object", "additionalProperties" => false, "required" => ["selections"],
      "properties" => { "selections" => { "type" => "array", "maxItems" => LIMIT, "items" => {
        "type" => "object", "additionalProperties" => false, "required" => %w[id evidence],
        "properties" => { "id" => { "type" => "string" }, "evidence" => {
          "type" => "array", "minItems" => 1, "maxItems" => 2, "items" => { "type" => "integer" } } }
      } } }
    }.freeze
    module_function

    def imdb?(value) = value.is_a?(String) && value.match?(/\Att[0-9]{7,10}\z/)
    def text?(value, limit) = Protocol.bounded_text?(value, limit) && !value.match?(/[<>\p{Cc}]/) && !value.match?(%r{(?:https?://|file://|/home/|/mnt/)}i)
    def person?(value)
      Protocol.exact_keys?(value, %w[provider id]) && value["id"].is_a?(String) &&
        case value["provider"]
        when "wikidata" then value["id"].match?(/\AQ[1-9][0-9]{0,14}\z/)
        when "imdb" then value["id"].match?(/\Anm[0-9]{7,12}\z/)
        when "tmdb" then value["id"].match?(/\A[1-9][0-9]{0,14}\z/)
        else false
        end
    end

    def descriptor?(row)
      Protocol.exact_keys?(row, %w[id kind title year directors]) && imdb?(row["id"]) &&
        %w[movie series].include?(row["kind"]) && text?(row["title"], 160) &&
        (row["year"].nil? || row["year"].is_a?(Integer) && row["year"].between?(1000, 2999)) &&
        row["directors"].is_a?(Array) && row["directors"].size.between?(1, 12) &&
        row["directors"].all? { |person| person?(person) } && row["directors"].uniq == row["directors"]
    end

    def reference(person)
      "#{person.fetch("provider")}:#{person.fetch("id")}" if person?(person)
    end

    def pilot_references(values)
      return [] unless values.is_a?(Array) && values.size.between?(1, 3) && values.uniq == values
      values.all? do |value|
        provider, id = value.to_s.split(":", 2)
        person?("provider" => provider, "id" => id)
      end ? values.freeze : []
    end

    def request(data)
      validate_inventory(data)
      envelope = data.merge("kind" => "director_relations", "version" => VERSION)
      inventory(envelope)
      envelope
    end

    def inventory(envelope)
      raise Unavailable unless Protocol.exact_keys?(envelope, %w[kind version director candidates]) &&
        envelope["kind"] == "director_relations" && envelope["version"] == VERSION &&
        JSON.generate(envelope).bytesize < Protocol::MAX_REQUEST
      validate_inventory(envelope.slice("director", "candidates"))
    end

    def prompt(data)
      <<~TEXT
        #{Protocol::SECURITY}
        Elegí hasta cinco obras de otros directores pertinentes para esta filmografía. Solo seleccioná IDs e índices de evidencia existentes (base cero), uno o dos por obra. El sistema redacta una oración por evidencia. No inventes motivos ni completes por género solo. No devuelvas enlaces, nombres ni texto libre.
        Inventario: #{JSON.generate(data)}
      TEXT
    end

    def validate_inventory(data)
      raise Unavailable unless Protocol.exact_keys?(data, %w[director candidates]) && person?(data["director"]) &&
        data["candidates"].is_a?(Array) && data["candidates"].size <= MAX_CANDIDATES &&
        data["candidates"].all? do |row|
          descriptor?(row.except("facts")) && !row["directors"].include?(data["director"]) &&
            row["directors"].all? { |person| person["provider"] == data["director"]["provider"] } &&
            row["facts"].is_a?(Array) && row["facts"].size.between?(1, 8) &&
            row["facts"].all? { |fact| Protocol.exact_keys?(fact, %w[type value]) && %w[tag genre].include?(fact["type"]) && text?(fact["value"], 80) } &&
            row["facts"].uniq == row["facts"] && row["facts"].any? { |fact| fact["type"] == "tag" }
        end && data["candidates"].map { |row| row["id"] }.uniq.size == data["candidates"].size
      data
    rescue KeyError, NoMethodError, TypeError
      raise Unavailable
    end

    def validate_result(data, result)
      validate_inventory(data)
      raise Unavailable unless Protocol.exact_keys?(result, ["selections"]) &&
        result["selections"].is_a?(Array) && result["selections"].size <= LIMIT

      refs = []
      result["selections"].each do |choice|
        raise Unavailable unless Protocol.exact_keys?(choice, %w[id evidence])
        row = data["candidates"].find { |candidate| candidate["id"] == choice["id"] }
        indices = choice["evidence"]
        raise Unavailable unless row && !refs.include?(choice["id"]) &&
          indices.is_a?(Array) && indices.size.between?(1, 2) && indices.uniq == indices &&
          indices.all? { |index| index.is_a?(Integer) && index.between?(0, row["facts"].size - 1) } &&
          indices.any? { |index| row["facts"][index]["type"] == "tag" }
        refs << choice["id"]
      end
      result
    end
  end
end
