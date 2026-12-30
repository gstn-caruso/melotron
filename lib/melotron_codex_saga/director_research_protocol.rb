require_relative "director_research_sources"
require_relative "screen_research_protocol"

module MelotronCodexSaga
  module DirectorResearchProtocol
    MODEL = "gpt-6.2-sol"
    EFFORT = "medium"
    SECURITY = ScreenResearchProtocol::SECURITY
    SCHEMA = DirectorRelationsProtocol::SCHEMA
    LIMIT = DirectorRelationsProtocol::LIMIT
    module_function

    def reference?(reference) = reference.is_a?(String) && reference.match?(/\Adirector:Q[1-9][0-9]{0,14}\z/)

    def input(reference)
      raise Unavailable unless reference?(reference)
      { "reference" => reference }
    end

    def prompt(data)
      <<~TEXT
        #{SECURITY}
        Consultá la única herramienta de filmografía pública del director #{data.fetch("reference")}. Elegí hasta cinco películas o series de otros directores con temas concretos compartidos. Seleccioná solamente ID y hasta dos índices de hechos (base cero) de los candidatos devueltos. La aplicación publica la filmografía propia y explica el motivo con esos datos. No inventes títulos, autores, relaciones, vínculos ni motivos libres.
      TEXT
    end

    def valid_work?(row, seed:, own:)
      return false unless row.is_a?(Hash) && ScreenResearchSources::QID.match?(row["qid"].to_s)
      descriptor = row.except("qid", "facts")
      return false unless DirectorRelationsProtocol.descriptor?(descriptor) &&
        row["directors"].all? { |person| person["provider"] == "wikidata" } &&
        row["directors"].any? { |person| person["id"] == seed } == own

      if own
        Protocol.exact_keys?(row, %w[id kind title year directors qid])
      else
        Protocol.exact_keys?(row, %w[id kind title year directors qid facts]) &&
          row["facts"].is_a?(Array) && row["facts"].size.between?(1, 2) &&
          row["facts"].uniq == row["facts"] && row["facts"].all? do |fact|
            Protocol.exact_keys?(fact, %w[type value qid]) && fact["type"] == "tag" &&
              ScreenResearchSources::QID.match?(fact["qid"].to_s) && DirectorRelationsProtocol.text?(fact["value"], 80)
          end
      end
    end

    def validate_result(data, result)
      reference = input(data["reference"]).fetch("reference")
      seed = reference.delete_prefix("director:")
      raise Unavailable unless Protocol.exact_keys?(result, %w[director filmography truncated recommendations]) &&
        result["director"] == seed && [true, false].include?(result["truncated"]) &&
        result["filmography"].is_a?(Array) && result["filmography"].size <= DirectorResearchSources::FILMOGRAPHY_LIMIT &&
        result["recommendations"].is_a?(Array) && result["recommendations"].size <= LIMIT &&
        result["filmography"].all? { |row| valid_work?(row, seed: seed, own: true) } &&
        result["recommendations"].all? { |row| valid_work?(row, seed: seed, own: false) }
      all = result["filmography"] + result["recommendations"]
      raise Unavailable unless all.map { |row| row["id"] }.uniq.size == all.size &&
        all.map { |row| row["qid"] }.uniq.size == all.size
      result
    end
  end

  class DirectorResearch
    Contract = DirectorResearchProtocol

    def initialize(reference, sources: DirectorResearchSources.new)
      @data = Contract.input(reference)
      @seed = reference.delete_prefix("director:")
      @sources = sources
    end

    def tools
      [{ type: "function", name: "director_catalog", description: "Consulta filmografía y temas de obras de otros directores, con identidades públicas comprobadas.",
        inputSchema: { type: "object", properties: {}, additionalProperties: false } }]
    end

    def max_calls = 1

    def call(tool, arguments)
      raise Unavailable unless tool == "director_catalog" && arguments == {} && !@filmography
      @filmography = @sources.filmography(@seed)
      @candidates = @sources.related(@seed)
      @candidates = @candidates.reject do |row|
        @filmography.fetch("works").any? { |own| own["id"] == row["id"] || own["qid"] == row["qid"] }
      end
      @inventory = {
        "director" => { "provider" => "wikidata", "id" => @seed },
        "candidates" => @candidates.map do |row|
          row.except("qid").merge("facts" => row.fetch("facts").map { |fact| fact.except("qid") }.uniq)
        end
      }
      DirectorRelationsProtocol.validate_inventory(@inventory)
      { "filmography" => @filmography, "candidates" => @inventory.fetch("candidates") }
    end

    def publish(selection)
      raise Unavailable unless @inventory
      DirectorRelationsProtocol.validate_result(@inventory, selection)
      recommendations = selection.fetch("selections").map do |choice|
        row = @candidates.find { |candidate| candidate["id"] == choice["id"] }
        facts = @inventory.fetch("candidates").find { |candidate| candidate["id"] == choice["id"] }.fetch("facts")
        row.merge("facts" => choice.fetch("evidence").map do |index|
          row.fetch("facts").find { |fact| fact.except("qid") == facts.fetch(index) }
        end)
      end
      Contract.validate_result(@data, { "director" => @seed, "filmography" => @filmography.fetch("works"),
        "truncated" => @filmography.fetch("truncated"), "recommendations" => recommendations })
    end
  end
end
