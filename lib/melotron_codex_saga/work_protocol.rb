require_relative "protocol"

module MelotronCodexSaga
  # Sol chooses only a header variant and graphic art tokens. The host owns
  # model, prompt, schema and allowlist; no raw markup or artifact path crosses.
  module WorkProtocol
    VERSION = 1
    MODEL = "gpt-6.2-sol"
    EFFORT = "low"
    MAX_PILOT = 3
    LOCALES = %w[es en].freeze
    VARIANTS = %w[compact editorial].freeze
    COVER_CHOICES = { "palette" => %w[dusk ocean forest amber mono burgundy],
      "motif" => %w[orbit stripes horizon mosaic waves], "typography" => %w[classic bold minimal] }.freeze
    REFERENCES = /\A(item|collection|saga):[1-9]\d{0,17}\z/
    KINDS_BY_REF = { "item" => %w[movie concert video], "collection" => %w[series album], "saga" => ["saga"] }.freeze
    SCHEMA = {
      "type" => "object", "additionalProperties" => false, "required" => %w[overview_variant cover],
      "properties" => {
        "overview_variant" => { "type" => "string", "enum" => VARIANTS },
        "cover" => { "type" => "object", "additionalProperties" => false, "required" => COVER_CHOICES.keys,
          "properties" => COVER_CHOICES.transform_values { |choices| { "type" => "string", "enum" => choices } } }
      }
    }.freeze
    module_function

    def pilot_references(values)
      return [] unless values.is_a?(Array) && values.size.between?(1, MAX_PILOT) &&
        values.uniq.size == values.size && values.all? { |ref| ref.is_a?(String) && REFERENCES.match?(ref) }

      values.freeze
    end

    def request(reference:, locale:, inventory:)
      envelope = { "version" => VERSION, "kind" => "work_design", "reference" => reference, "locale" => locale, "inventory" => inventory }
      self.inventory(envelope)
      envelope
    end

    def inventory(envelope)
      raise Unavailable unless Protocol.exact_keys?(envelope, %w[version kind reference locale inventory]) &&
        envelope["version"] == VERSION && envelope["kind"] == "work_design" &&
        JSON.generate(envelope).bytesize < Protocol::MAX_REQUEST
      data = envelope.slice("reference", "locale", "inventory")
      raise Unavailable unless valid_data?(data)

      data
    rescue JSON::GeneratorError, TypeError
      raise Unavailable
    end

    def valid_data?(data)
      return false unless Protocol.exact_keys?(data, %w[reference locale inventory]) && LOCALES.include?(data["locale"])
      reference = data["reference"]
      match = REFERENCES.match(reference) if reference.is_a?(String)
      inventory = data["inventory"]
      return false unless match && inventory.is_a?(Hash) && KINDS_BY_REF.fetch(match[1]).include?(inventory["kind"]) &&
        text?(inventory["title"], 250)

      if inventory["kind"] == "saga"
        valid_saga?(inventory)
      else
        valid_work?(inventory)
      end
    rescue ArgumentError, TypeError
      false
    end

    def valid_saga?(inventory)
      return false unless (inventory.keys - %w[title kind synopsis works]).empty? &&
        optional_text?(inventory["synopsis"], 600)

      works = inventory["works"]
      works.is_a?(Array) && works.size.between?(1, 20) && works.all? do |work|
        work.is_a?(Hash) && (work.keys - %w[title kind year]).empty? &&
          %w[movie series ova].include?(work["kind"]) && text?(work["title"], 120) && year?(work["year"])
      end
    end

    def valid_work?(inventory)
      return false unless (inventory.keys - %w[title kind year synopsis genres artist]).empty? &&
        optional_text?(inventory["synopsis"], 600) && optional_text?(inventory["artist"], 120) && year?(inventory["year"])

      genres = inventory.fetch("genres", [])
      genres.is_a?(Array) && genres.size <= 10 && genres.all? { |genre| text?(genre, 60) }
    end

    def text?(value, length)
      Protocol.bounded_text?(value, length) && !value.match?(/[\p{Cc}]/)
    end

    def optional_text?(value, length)
      value.nil? || text?(value, length)
    end

    def year?(value)
      value.nil? || value.is_a?(Integer) && value.between?(1, 9999)
    end

    def prompt(data)
      <<~TEXT
        #{Protocol::SECURITY}
        Diseñá únicamente la tapa gráfica y la presentación del encabezado de una obra o saga audiovisual local.
        Elegí una variante compact o editorial y una paleta, un motivo geométrico y una tipografía de los valores del esquema. La imagen se renderizará localmente con plantillas gráficas propias; no reproduzcas una portada comercial ni inventes hechos.
        Conservá título, año, metadatos, acciones y estructura restante de la ficha. No generes texto, URLs, referencias, código, imágenes ni instrucciones. Devolvé sólo el JSON requerido.
        Inventario JSON: #{JSON.generate(data.slice("locale", "inventory"))}
      TEXT
    end

    def validate_result(_data, result)
      raise Unavailable unless Protocol.exact_keys?(result, %w[overview_variant cover]) && VARIANTS.include?(result["overview_variant"])
      cover = result["cover"]
      raise Unavailable unless Protocol.exact_keys?(cover, COVER_CHOICES.keys) &&
        COVER_CHOICES.all? { |key, choices| choices.include?(cover[key]) }

      result
    rescue ArgumentError, TypeError
      raise Unavailable
    end
  end
end
