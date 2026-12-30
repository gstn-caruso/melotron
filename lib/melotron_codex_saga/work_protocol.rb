require_relative "protocol"

module MelotronCodexSaga
  # Sol chooses only a header variant and graphic art tokens. The host owns
  # model, prompt, schema and allowlist; no raw markup or artifact path crosses.
  module WorkProtocol
    VERSION = 1
    BACKGROUND_VERSION = 2
    BACKGROUND_TEMPLATES = %w[neutral feudal_japan].freeze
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
    BACKGROUND_SCHEMA = SCHEMA.merge("required" => %w[overview_variant cover background],
      "properties" => SCHEMA.fetch("properties").merge(
        "background" => { "type" => "object", "additionalProperties" => false,
          "required" => %w[template palette], "properties" => {
            "template" => { "type" => "string", "enum" => BACKGROUND_TEMPLATES },
            "palette" => { "type" => "string", "enum" => COVER_CHOICES.fetch("palette") }
          } })).freeze
    module_function

    def pilot_references(values)
      return [] unless values.is_a?(Array) && values.size.between?(1, MAX_PILOT) &&
        values.uniq.size == values.size && values.all? { |ref| ref.is_a?(String) && REFERENCES.match?(ref) }

      values.freeze
    end

    def request(reference:, locale:, inventory:)
      envelope = { "version" => (background?(inventory) ? BACKGROUND_VERSION : VERSION), "kind" => "work_design", "reference" => reference, "locale" => locale, "inventory" => inventory }
      self.inventory(envelope)
      envelope
    end

    def inventory(envelope)
      raise Unavailable unless Protocol.exact_keys?(envelope, %w[version kind reference locale inventory]) &&
        envelope["version"] == (background?(envelope["inventory"]) ? BACKGROUND_VERSION : VERSION) && envelope["kind"] == "work_design" &&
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
      allowed = %w[title kind synopsis works]
      if background?(inventory)
        return false unless COVER_CHOICES.fetch("palette").include?(inventory["poster_palette"])
        return false unless background_templates?(inventory)
        allowed += %w[poster_palette background_templates]
      end
      return false unless (inventory.keys - allowed).empty? &&
        optional_text?(inventory["synopsis"], 600)

      works = inventory["works"]
      works.is_a?(Array) && works.size.between?(1, 20) && works.all? do |work|
        work.is_a?(Hash) && (work.keys - %w[title kind year]).empty? &&
          %w[movie series ova].include?(work["kind"]) && text?(work["title"], 120) && year?(work["year"])
      end
    end

    def background?(inventory)
      inventory.is_a?(Hash) && inventory.key?("poster_palette")
    end

    def background_templates?(inventory)
      [["neutral"], BACKGROUND_TEMPLATES].include?(inventory["background_templates"])
    end

    def schema_for(data)
      background?(data["inventory"]) ? BACKGROUND_SCHEMA : SCHEMA
    end

    def valid_work?(inventory)
      allowed = %w[title kind year synopsis genres artist]
      if background?(inventory)
        return false unless inventory["kind"] == "movie" && COVER_CHOICES.fetch("palette").include?(inventory["poster_palette"])
        return false unless background_templates?(inventory)
        allowed += %w[poster_palette background_templates]
      end
      return false unless (inventory.keys - allowed).empty? &&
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
      if background?(data["inventory"])
        return <<~TEXT
          #{Protocol::SECURITY}
          Diseñá en una única respuesta la tapa gráfica y un fondo de ficha de película o saga. Elegí variante, paleta, motivo y tipografía de tapa según el esquema. Elegí únicamente una de las opciones autorizadas en background_templates, derivadas de la evidencia explícita del catálogo; no deduzcas escenarios por título ni por género.
          Conservá exactamente la familia de color poster_palette. El fondo y la tapa gráfica original se aplican por separado; no reproduzcas una carátula comercial, no inventes hechos, no generes código, texto, rutas, URLs ni recursos. Devolvé sólo el JSON del esquema.
          Inventario JSON: #{JSON.generate(data.slice("locale", "inventory"))}
        TEXT
      end

      <<~TEXT
        #{Protocol::SECURITY}
        Diseñá únicamente la tapa gráfica y la presentación del encabezado de una obra o saga audiovisual local.
        Elegí una variante compact o editorial y una paleta, un motivo geométrico y una tipografía de los valores del esquema. La imagen se renderizará localmente con plantillas gráficas propias; no reproduzcas una portada comercial ni inventes hechos.
        Conservá título, año, metadatos, acciones y estructura restante de la ficha. No generes texto, URLs, referencias, código, imágenes ni instrucciones. Devolvé sólo el JSON requerido.
        Inventario JSON: #{JSON.generate(data.slice("locale", "inventory"))}
      TEXT
    end

    def validate_result(data, result)
      keys = %w[overview_variant cover]
      if background?(data["inventory"])
        keys << "background"
        background = result.is_a?(Hash) && result["background"]
        raise Unavailable unless Protocol.exact_keys?(background, %w[template palette]) &&
          BACKGROUND_TEMPLATES.include?(background["template"]) &&
          background["palette"] == data["inventory"]["poster_palette"]
      end
      raise Unavailable unless Protocol.exact_keys?(result, keys) && VARIANTS.include?(result["overview_variant"])
      cover = result["cover"]
      raise Unavailable unless Protocol.exact_keys?(cover, COVER_CHOICES.keys) &&
        COVER_CHOICES.all? { |key, choices| choices.include?(cover[key]) }

      if background?(data["inventory"]) && !data["inventory"].fetch("background_templates").include?(result.dig("background", "template"))
        return result.merge("background" => result.fetch("background").merge("template" => "neutral"))
      end

      result
    rescue ArgumentError, TypeError
      raise Unavailable
    end
  end
end
