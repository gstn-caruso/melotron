require Rails.root.join("lib/melotron_codex_saga/bridge_client")
require Rails.root.join("lib/melotron_codex_saga/music_research_protocol")
require Rails.root.join("lib/melotron_codex_saga/screen_research_protocol")
require Rails.root.join("lib/melotron_codex_saga/entity_research_protocol")

# The same private bridge validates the typed public identity and included
# quota; this adapter never sends catalogue paths, titles or profile history.
class CatalogEntityResearchModel
  attr_reader :attempt_metrics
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
    @attempt_metrics = nil
    submitted = false
    received = false
    raise MelotronCodexSaga::Unavailable unless allows?(reference || artist_id)
    contract, input, envelope = if artist_id
      protocol = MelotronCodexSaga::MusicResearchProtocol
      [protocol, { "artist_id" => artist_id }, MelotronCodexSaga::EntityResearchProtocol.request(artist_id: artist_id)]
    else
      protocol = @seed.kind == "director" ? MelotronCodexSaga::DirectorResearchProtocol : MelotronCodexSaga::ScreenResearchProtocol
      data = { "reference" => reference }
      data["wikidata_qid"] = @seed.wikidata_qid if @seed.wikidata_qid
      [protocol, data, MelotronCodexSaga::EntityResearchProtocol.request(reference: reference, wikidata_qid: @seed.wikidata_qid)]
    end
    raise MelotronCodexSaga::Unavailable unless current_seed?
    submitted = true
    receipt = MelotronCodexSaga::EntityResearchProtocol.validate_result(input, @transport.generate(envelope))
    received = true
    @attempt_metrics = receipt.fetch("attempt")
    result = contract.validate_result(input, receipt.fetch("publication"))
    raise MelotronCodexSaga::Unavailable unless current_seed?
    result
  rescue MelotronCodexSaga::EntityResearchFailure => error
    @attempt_metrics = error.attempt
    CatalogResearchCooldowns.new(@source).remember(error.cooldown) if error.cooldown
    raise
  rescue MelotronCodexSaga::ProviderCooldown => error
    CatalogResearchCooldowns.new(@source).remember(error)
    raise
  rescue MelotronCodexSaga::Unavailable
    raise unless @seed.kind == "director" && (!submitted || received)
    @attempt_metrics ||= { "turn_started" => false, "tokens" => nil }
    raise MelotronCodexSaga::EntityResearchFailure.new(@attempt_metrics, uncertain: false)
  end

  private

  def current_seed?
    MediaSource.new.key == @source.key && CatalogResearchInventory.new(@source).current?(@seed)
  end
end
