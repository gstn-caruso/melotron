require_relative "protocol"

module MelotronCodexSaga
  # A separate versioned editorial task on the existing fixed Luna provider.
  # No caller-supplied prompt, arbitrary model, URLs or paths cross this boundary.
  module ContextProtocol
    VERSION = 2
    MAX_PILOT = 3
    REF = /\A(?:saga|collection):[1-9]\d{0,17}\z/
    SERIES_REF = /\Acollection:[1-9]\d{0,17}\z/
    SERIES_SCHEMA = { "type" => "object", "additionalProperties" => false, "required" => ["summary"],
      "properties" => { "summary" => { "type" => "string", "minLength" => 1, "maxLength" => 400 } } }.freeze
    SAGA_SCHEMA = Protocol::SCHEMA.merge("required" => %w[summary cover works series_overviews],
      "properties" => Protocol::SCHEMA.fetch("properties").merge(
        "summary" => { "type" => "string", "minLength" => 1, "maxLength" => 900 },
        "series_overviews" => { "type" => "array", "minItems" => 0, "maxItems" => MAX_PILOT - 1,
          "items" => { "type" => "object", "additionalProperties" => false, "required" => %w[ref summary],
            "properties" => { "ref" => { "type" => "string" }, "summary" => SERIES_SCHEMA.fetch("properties").fetch("summary") } } }
      )).freeze
    module_function

    def pilot_references(values)
      return [] unless values.is_a?(Array) && values.size.between?(1, MAX_PILOT) &&
        values.uniq.size == values.size && values.all? { |ref| ref.is_a?(String) && REF.match?(ref) }

      values.freeze
    end

    def request(reference:, inventory:)
      envelope = { "version" => VERSION, "kind" => "catalog_descriptions", "reference" => reference, "inventory" => inventory }
      self.inventory(envelope)
      envelope
    end

    def inventory(envelope)
      raise Unavailable unless Protocol.exact_keys?(envelope, %w[version kind reference inventory]) &&
        envelope["version"] == VERSION && envelope["kind"] == "catalog_descriptions" &&
        JSON.generate(envelope).bytesize < Protocol::MAX_REQUEST
      reference = envelope["reference"]
      data = envelope["inventory"]
      raise Unavailable unless reference.is_a?(String) && REF.match?(reference) && data.is_a?(Hash)

      if reference.start_with?("saga:")
        raise Unavailable unless valid_saga?(data)
      else
        raise Unavailable unless valid_series?(data) && data["ref"] == reference
      end
      { "reference" => reference, "inventory" => data }
    rescue JSON::GeneratorError, TypeError, ArgumentError
      raise Unavailable
    end

    def saga?(data) = data.fetch("reference").start_with?("saga:")

    def authorized?(data, pilot)
      refs = [data["reference"]]
      refs.concat(data.fetch("inventory").fetch("series_overview_inputs").map { |row| row.fetch("ref") }) if saga?(data)
      refs.uniq.size <= MAX_PILOT && (refs - pilot).empty?
    end

    def valid_series?(row)
      row.is_a?(Hash) && (%w[ref title synopsis] - row.keys).empty? &&
        (row.keys - %w[ref title synopsis year]).empty? && row["ref"].is_a?(String) && SERIES_REF.match?(row["ref"]) &&
        Protocol.bounded_text?(row["title"], 120) && Protocol.bounded_text?(row["synopsis"], 1200) &&
        row["synopsis"].length >= 40 && (row["year"].nil? || row["year"].is_a?(Integer) && row["year"].between?(1, 9999))
    end

    def valid_saga?(data)
      return false unless Protocol.exact_keys?(data, %w[title episodes_by_season extra_count cover_candidates works series_overview_inputs])
      expanded = data["works"]
      return false unless expanded.is_a?(Array) && expanded.all? do |entry|
        entry.is_a?(Hash) && (entry["synopsis"].nil? || Protocol.bounded_text?(entry["synopsis"], 600))
      end

      # Reuse established v1 role, count, cover and membership validation;
      # the longer synopsis is separately validated above.
      base = data.reject { |key, _| key == "series_overview_inputs" }.merge("works" => expanded.map do |work|
        work["synopsis"] ? work.merge("synopsis" => work["synopsis"][0, 120]) : work
      end)
      Protocol.inventory("version" => 1, "kind" => "saga_editorial", "inventory" => base)
      series = expanded.select { |work| work["role"] == "series" }.map { |work| work["ref"] }
      inputs = data["series_overview_inputs"]
      inputs.is_a?(Array) && inputs.size < MAX_PILOT && inputs.all? { |row| valid_series?(row) && series.include?(row["ref"]) } &&
        inputs.map { |row| row["ref"] }.uniq.size == inputs.size
    rescue Unavailable, TypeError, ArgumentError
      false
    end

    def schema_for(data) = saga?(data) ? SAGA_SCHEMA : SERIES_SCHEMA

    def prompt(data)
      description_instruction = "Redactá 1–2 frases factuales de qué trata la serie, máximo 400 caracteres (preferí 200–400 si alcanza la fuente). No opiniones, spoilers ni hechos ajenos a la sinopsis."
      if saga?(data)
        <<~TEXT
          #{Protocol::SECURITY}
          Describí el universo de la saga: premisa, contexto y relaciones documentadas; hasta dos párrafos breves, máximo 900 caracteres, preferí 300–900 sólo si alcanza la evidencia.
          No reemplaces la descripción con un listado de conteos. No inventes datos, historia o spoilers. Conservá todas las obras y roles sin omitir ni duplicar; portada sólo de cover_candidates o null.
          Para cada ref de series_overview_inputs: #{description_instruction} Devolvé exactamente esas refs, ninguna otra.
          Inventario JSON: #{JSON.generate(data.fetch("inventory"))}
        TEXT
      else
        <<~TEXT
          #{Protocol::SECURITY}
          #{description_instruction}
          Inventario JSON: #{JSON.generate(data.fetch("inventory").reject { |key, _| key == "ref" })}
        TEXT
      end
    end

    def valid_summary?(summary, limit:, paragraphs: false)
      Protocol.bounded_text?(summary, limit) && !summary.delete(paragraphs ? "\n" : "").match?(/[<>\p{Cc}]/) &&
        (!paragraphs || summary.strip.split(/\n+/).size <= 2)
    end

    def validate_result(data, result)
      if saga?(data)
        raise Unavailable unless Protocol.exact_keys?(result, %w[summary cover works series_overviews]) &&
          valid_summary?(result["summary"], limit: 900, paragraphs: true)
        # v1 verifies the order, cover and exact work roles; descriptive
        # content is validated independently for the new limit/paragraphs.
        raise Unavailable unless Protocol.valid_works_and_cover?(data.fetch("inventory"), result)
        refs = data.fetch("inventory").fetch("series_overview_inputs").map { |row| row.fetch("ref") }
        rows = result["series_overviews"]
        raise Unavailable unless rows.is_a?(Array) && rows.size == refs.size &&
          rows.all? { |row| Protocol.exact_keys?(row, %w[ref summary]) && refs.include?(row["ref"]) && valid_summary?(row["summary"], limit: 400) } &&
          rows.map { |row| row["ref"] }.uniq.size == refs.size
      else
        raise Unavailable unless Protocol.exact_keys?(result, ["summary"]) && valid_summary?(result["summary"], limit: 400)
      end
      result
    end
  end
end
