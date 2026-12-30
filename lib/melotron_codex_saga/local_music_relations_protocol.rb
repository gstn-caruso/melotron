require_relative "protocol"

module MelotronCodexSaga
  # A distinct, tool-free request for local music. Sol selects observed
  # catalogue relations; the application verbalizes the selected evidence.
  module LocalMusicRelationsProtocol
    VERSION = 1
    MODEL = "gpt-6.2-sol"
    EFFORT = "low"
    LIMIT = 5
    MAX_CANDIDATES = 24
    MAX_PER_ARTIST = 2
    MAX_PILOT = 3
    STRONG_FACTS = %w[artist genre tag performer composer arranger producer].freeze
    FACTS = (STRONG_FACTS + %w[artist_name performer_name composer_name arranger_name producer_name label]).freeze
    SCHEMA = {
      "type"=>"object","additionalProperties"=>false,"required"=>["selections"],
      "properties"=>{"selections"=>{"type"=>"array","maxItems"=>LIMIT,"items"=>{
        "type"=>"object","additionalProperties"=>false,"required"=>%w[ref evidence],
        "properties"=>{"ref"=>{"type"=>"string"},"evidence"=>{"type"=>"array","minItems"=>1,"maxItems"=>2,"items"=>{"type"=>"integer"}}}
      }}}
    }.freeze
    module_function

    def pilot_references(values)
      return [] unless values.is_a?(Array) && values.size.between?(1,MAX_PILOT) && values.uniq==values && values.all? { |ref| reference?(ref) }
      values
    end

    def strong_fact?(type) = STRONG_FACTS.include?(type)
    def reference?(value) = value.is_a?(String) && Protocol::REF.match?(value)
    def text?(value, max) = Protocol.bounded_text?(value,max) && !value.match?(/[\p{Cc}<>]/) && !value.match?(%r{(?:https?://|file://|/home/|/mnt/)}i)
    def entry?(row) = Protocol.exact_keys?(row,%w[ref title artist year]) && reference?(row["ref"]) &&
      text?(row["title"],160) && text?(row["artist"],120) && (row["year"].nil? || row["year"].is_a?(Integer) && row["year"].between?(1,9999))

    def request(seed:, candidates:)
      envelope = {"version"=>VERSION,"kind"=>"local_music_relations","seed"=>seed,"candidates"=>candidates}
      inventory(envelope)
      envelope
    end

    def inventory(envelope)
      raise Unavailable unless Protocol.exact_keys?(envelope,%w[version kind seed candidates]) &&
        envelope["version"]==VERSION && envelope["kind"]=="local_music_relations" &&
        JSON.generate(envelope).bytesize < Protocol::MAX_REQUEST && entry?(envelope["seed"])
      rows=envelope["candidates"]
      raise Unavailable unless rows.is_a?(Array) && rows.size.between?(1,MAX_CANDIDATES) &&
        rows.all? { |row| Protocol.exact_keys?(row,%w[ref title artist year facts]) &&
          entry?(row.except("facts")) && row["facts"].is_a?(Array) && row["facts"].size.between?(1,8) &&
          row["facts"].all? { |fact| Protocol.exact_keys?(fact,%w[type value]) && FACTS.include?(fact["type"]) && text?(fact["value"],80) } &&
          row["facts"].uniq==row["facts"] && row["facts"].any? { |fact| strong_fact?(fact["type"]) } }
      refs=rows.map { |row| row["ref"] }
      raise Unavailable unless refs.uniq==refs && !refs.include?(envelope["seed"]["ref"])
      envelope.slice("seed","candidates")
    rescue TypeError, JSON::GeneratorError, NoMethodError
      raise Unavailable
    end

    def prompt(data)
      <<~TEXT
        #{Protocol::SECURITY}
        Seleccioná como máximo cinco obras relacionadas de esta biblioteca local. Elegí únicamente refs de candidates y uno o dos índices de evidence (base cero, dentro de facts) que justifiquen esa elección. Priorizá relaciones pertinentes y diversidad; como máximo dos por artista. Si no hay evidencia convincente, devolvé menos o ninguna. No escribas nombres, razones libres, enlaces, datos nuevos ni código. La aplicación redactará una oración por evidencia elegida.
        Inventario JSON: #{JSON.generate(data)}
      TEXT
    end

    def validate_result(data,result)
      raise Unavailable unless Protocol.exact_keys?(result,["selections"]) && result["selections"].is_a?(Array) && result["selections"].size<=LIMIT
      candidates=data.fetch("candidates").to_h { |row| [row.fetch("ref"),row] }
      refs=[]; artists=Hash.new(0)
      result["selections"].each do |selection|
        raise Unavailable unless Protocol.exact_keys?(selection,%w[ref evidence])
        row=candidates[selection["ref"]]; indices=selection["evidence"]
        raise Unavailable unless row && !refs.include?(selection["ref"]) && indices.is_a?(Array) &&
          indices.size.between?(1,2) && indices.uniq==indices && indices.all? { |i| i.is_a?(Integer) && i.between?(0,row["facts"].size-1) }
        raise Unavailable unless indices.any? { |i| strong_fact?(row["facts"][i]["type"]) }
        key=row["artist"].downcase(:fold).unicode_normalize
        raise Unavailable if (artists[key]+=1)>MAX_PER_ARTIST
        refs << selection["ref"]
      end
      result
    rescue NoMethodError, KeyError, TypeError
      raise Unavailable
    end

    def reason(facts)
      sentences=facts.map do |fact|
        value=fact.fetch("value").tr(".!?", "···")
        case fact.fetch("type")
        when "artist" then "Es otra obra de #{value}."
        when "genre" then "Comparte el género #{value}."
        when "tag" then "Comparte la etiqueta #{value}."
        when "label" then "Figura el mismo nombre de sello: #{value}."
        when "artist_name" then "Figura el mismo nombre de artista: #{value}."
        when "performer_name" then "Figura el mismo nombre de intérprete: #{value}."
        when "composer_name" then "Figura el mismo nombre en composición: #{value}."
        when "arranger_name" then "Figura el mismo nombre en arreglos: #{value}."
        when "producer_name" then "Figura el mismo nombre en producción: #{value}."
        when "performer" then "Comparte intérprete: #{value}."
        when "composer" then "Comparte composición de #{value}."
        when "arranger" then "Comparte arreglos de #{value}."
        when "producer" then "Comparte producción de #{value}."
        end
      end
      sentences.join(" ").slice(0,300)
    end
  end
end
