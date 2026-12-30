require_relative "music_research_protocol"
require_relative "screen_research_protocol"
require_relative "director_research_protocol"
require_relative "entity_research_telemetry"

module MelotronCodexSaga
  # Distinct request kind is the only route to the operator-approved quota
  # policy. Legacy screen/music pilot requests never inherit that policy.
  module EntityResearchProtocol
    VERSION = 1

    module_function

    def request(reference: nil, artist_id: nil, wikidata_qid: nil)
      envelope = { "version" => VERSION, "kind" => "catalog_entity_research" }
      if artist_id
        raise Unavailable if reference || wikidata_qid
        envelope["artist_id"] = artist_id
      else
        envelope["reference"] = reference
        envelope["wikidata_qid"] = wikidata_qid unless wikidata_qid.nil?
      end
      inventory(envelope)
      envelope
    end

    def inventory(envelope)
      raise Unavailable unless envelope.is_a?(Hash) && envelope["version"] == VERSION &&
        envelope["kind"] == "catalog_entity_research"
      if Protocol.exact_keys?(envelope, %w[version kind artist_id])
        contract_data(envelope)[1]
      elsif [%w[version kind reference], %w[version kind reference wikidata_qid]].any? { |keys| Protocol.exact_keys?(envelope, keys) }
        contract_data(envelope)[1]
      else
        raise Unavailable
      end
    end

    def contract_data(data)
      if data.key?("artist_id")
        envelope = MusicResearchProtocol.request(artist_id: data["artist_id"])
        [MusicResearchProtocol, MusicResearchProtocol.inventory(envelope)]
      elsif DirectorResearchProtocol.reference?(data["reference"])
        raise Unavailable if data.key?("wikidata_qid")
        [DirectorResearchProtocol, DirectorResearchProtocol.input(data["reference"])]
      else
        raise Unavailable if data.key?("wikidata_qid") && !ScreenResearchProtocol.qid?(data["wikidata_qid"])
        envelope = ScreenResearchProtocol.request(reference: data["reference"], wikidata_qid: data["wikidata_qid"])
        [ScreenResearchProtocol, ScreenResearchProtocol.inventory(envelope)]
      end
    end

    def validate_result(data, result)
      contract, input = contract_data(data)
      raise Unavailable unless Protocol.exact_keys?(result, %w[publication attempt])
      EntityResearchTelemetry.validate!(result["attempt"])
      raise Unavailable unless result["attempt"]["turn_started"]
      contract.validate_result(input, result["publication"])
      result
    end
  end
end
