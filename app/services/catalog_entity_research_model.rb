require Rails.root.join("lib/melotron_codex_saga/bridge_client")
require Rails.root.join("lib/melotron_codex_saga/music_research_protocol")
require Rails.root.join("lib/melotron_codex_saga/screen_research_protocol")
require Rails.root.join("lib/melotron_codex_saga/entity_research_protocol")

# The same private bridge validates the typed public identity and included
# quota; this adapter never sends catalogue paths, titles or profile history.
class CatalogEntityResearchModel
  def self.enabled?
    ENV["MELOTRON_ENTITY_RESEARCH_ENABLED"] == "1" && ENV["MELOTRON_ENTITY_RESEARCH_SOCKET"].to_s.start_with?("/")
  end

  def initialize(seed, source:, transport: nil)
    @seed, @source = seed, source
    @transport = transport || MelotronCodexSaga::BridgeClient.new(path: ENV["MELOTRON_ENTITY_RESEARCH_SOCKET"])
  end

  def enabled? = self.class.enabled?
  def allows?(reference) = enabled? && reference == @seed.reference

  def generate(reference: nil, artist_id: nil)
    raise MelotronCodexSaga::Unavailable unless allows?(reference || artist_id)
    contract, input, envelope = if artist_id
      protocol = MelotronCodexSaga::MusicResearchProtocol
      [protocol, { "artist_id" => artist_id }, MelotronCodexSaga::EntityResearchProtocol.request(artist_id: artist_id)]
    else
      protocol = MelotronCodexSaga::ScreenResearchProtocol
      data = { "reference" => reference }
      data["wikidata_qid"] = @seed.wikidata_qid if @seed.wikidata_qid
      [protocol, data, MelotronCodexSaga::EntityResearchProtocol.request(reference: reference, wikidata_qid: @seed.wikidata_qid)]
    end
    raise MelotronCodexSaga::Unavailable unless current_seed?
    result = contract.validate_result(input, @transport.generate(envelope))
    raise MelotronCodexSaga::Unavailable unless current_seed?
    result
  rescue MelotronCodexSaga::ProviderCooldown => error
    CatalogResearchCooldowns.new(@source).remember(error)
    raise
  end

  private

  def current_seed?
    MediaSource.new.key == @source.key && CatalogResearchInventory.new(@source).current?(@seed)
  end
end
