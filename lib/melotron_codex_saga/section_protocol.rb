require "date"
require_relative "protocol"

module MelotronCodexSaga
  # Limited declarative layout; no markup, URLs, commands, arbitrary labels
  # or model selection can cross the private bridge.
  module SectionProtocol
    VERSION = 1
    MODEL = "gpt-6.3-astra"
    EFFORT = "medium"
    SURFACES = %w[home movies series anime documentaries music concerts].freeze
    VARIANTS = %w[standard compact featured_grid].freeze
    LOCALES = %w[es en].freeze
    MAX_PILOT_SURFACES = 2
    MAX_SHELVES = 12
    MAX_CANDIDATES = 24
    MAX_SELECTED = 12
    KEY = /\A(?:sagas|home:[a-z0-9_:-]{1,60}|(?:genre|catalog|concert):[a-f0-9]{16})\z/
    REF = /\A(?:item|collection|saga):[1-9]\d{0,17}\z/
    SCHEMA = {
      "type" => "object", "additionalProperties" => false, "required" => ["sections"], "properties" => {
        "sections" => { "type" => "array", "minItems" => 1, "maxItems" => MAX_SHELVES, "items" => {
          "type" => "object", "additionalProperties" => false, "required" => %w[key variant entries], "properties" => {
            "key" => { "type" => "string" }, "variant" => { "type" => "string", "enum" => VARIANTS },
            "entries" => { "type" => "array", "minItems" => 1, "maxItems" => MAX_SELECTED, "items" => { "type" => "string" } }
          }
        } }
      }
    }.freeze
    module_function

    def pilot_surfaces(values)
      return [] unless values.is_a?(Array) && values.size.between?(1, MAX_PILOT_SURFACES) &&
        values.uniq.size == values.size && (values - SURFACES).empty?

      values.freeze
    end

    def request(data)
      envelope = { "version" => VERSION, "kind" => "section_design", "inventory" => data }
      inventory(envelope)
      envelope
    end

    def inventory(envelope)
      raise Unavailable unless Protocol.exact_keys?(envelope, %w[version kind inventory]) &&
        envelope["version"] == VERSION && envelope["kind"] == "section_design" && JSON.generate(envelope).bytesize < Protocol::MAX_REQUEST
      data = envelope["inventory"]
      raise Unavailable unless Protocol.exact_keys?(data, %w[surface period shelves]) &&
        SURFACES.include?(data["surface"]) && valid_period?(data["period"])
      shelves = data["shelves"]
      raise Unavailable unless shelves.is_a?(Array) && shelves.size.between?(1, MAX_SHELVES) &&
        shelves.all? { |shelf| valid_shelf?(shelf) } && shelves.map { |shelf| shelf["key"] }.uniq.size == shelves.size
      data
    rescue JSON::GeneratorError, TypeError
      raise Unavailable
    end

    def valid_period?(value)
      value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-01\z/) && Date.iso8601(value).day == 1
    rescue Date::Error
      false
    end

    def valid_shelf?(shelf)
      return false unless Protocol.exact_keys?(shelf, %w[key title entries]) && shelf["key"].is_a?(String) &&
        KEY.match?(shelf["key"]) && text?(shelf["title"])
      entries = shelf["entries"]
      entries.is_a?(Array) && entries.size.between?(1, MAX_CANDIDATES) &&
        entries.all? { |entry| valid_entry?(entry) } && entries.map { |entry| entry["ref"] }.uniq.size == entries.size
    end

    def valid_entry?(entry)
      Protocol.exact_keys?(entry, %w[ref title year]) && entry["ref"].is_a?(String) &&
        REF.match?(entry["ref"]) && text?(entry["title"]) &&
        (entry["year"].nil? || entry["year"].is_a?(Integer) && entry["year"].between?(1, 9999))
    end

    def text?(value)
      Protocol.bounded_text?(value, 80) && value.bytesize <= 80 && !value.match?(/[<>\p{Cc}]/)
    end

    def prompt(data)
      <<~TEXT
        #{Protocol::SECURITY}
        Diseñá la portada mensual de esta sección de una biblioteca multimedia local. Elegí y ordená estantes y obras con criterio editorial, variedad y descubrimiento. Los bloques no elegidos quedan disponibles en el catálogo. Usá sólo secciones y referencias de su propio estante, sin repetir obras entre secciones. Elegí variant entre standard, compact y featured_grid. No inventes etiquetas, obras, datos, enlaces, rutas ni texto. Devolvé únicamente JSON válido según el esquema.
        Inventario JSON: #{JSON.generate(data)}
      TEXT
    end

    def validate_result(data, result)
      raise Unavailable unless valid_plan_shape?(result)

      choices = data.fetch("shelves").to_h { |shelf| [shelf.fetch("key"), shelf.fetch("entries").map { |entry| entry.fetch("ref") }] }
      valid = result.fetch("sections").all? do |section|
        choices.key?(section["key"]) && section["entries"].all? { |ref| choices.fetch(section["key"]).include?(ref) }
      end
      raise Unavailable unless valid

      result
    end

    # Cheap defensive read of a persisted publication (without rebuilding the
    # catalogue or calling a model). UI additionally resolves current members.
    def valid_plan_shape?(result)
      return false unless Protocol.exact_keys?(result, ["sections"])

      sections = result["sections"]
      return false unless sections.is_a?(Array) && sections.size.between?(1, MAX_SHELVES) &&
        sections.all? { |section| valid_selection_shape?(section) }

      keys = sections.map { |section| section.fetch("key") }
      references = sections.flat_map { |section| section.fetch("entries") }
      keys.uniq.size == keys.size && references.uniq.size == references.size
    rescue ArgumentError, TypeError
      false
    end

    def valid_selection_shape?(section)
      Protocol.exact_keys?(section, %w[key variant entries]) && section["key"].is_a?(String) && KEY.match?(section["key"]) &&
        VARIANTS.include?(section["variant"]) && section["entries"].is_a?(Array) &&
        section["entries"].size.between?(1, MAX_SELECTED) &&
        section["entries"].all? { |ref| ref.is_a?(String) && REF.match?(ref) }
    end
  end
end
