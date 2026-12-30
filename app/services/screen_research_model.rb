require Rails.root.join("lib/melotron_codex_saga/bridge_client")
require Rails.root.join("lib/melotron_codex_saga/screen_research_protocol")

class ScreenResearchModel
  Contract = MelotronCodexSaga::ScreenResearchProtocol

  def self.pilot
    Contract.pilot_ids(ENV.fetch("MELOTRON_SCREEN_RESEARCH_PILOT", "").split(",").map(&:strip).reject(&:empty?))
  end

  def initialize(path: ENV["MELOTRON_SCREEN_RESEARCH_SOCKET"], enabled: ENV["MELOTRON_SCREEN_RESEARCH_ENABLED"] == "1",
    pilot: self.class.pilot, transport: nil, source_key: MediaSource.new.key, expected_signature: nil)
    @path, @enabled = path.to_s.strip, enabled
    @pilot = Contract.pilot_ids(pilot)
    @source_key, @expected_signature = source_key, expected_signature
    @transport = transport || MelotronCodexSaga::BridgeClient.new(path: @path)
  end

  def enabled? = @enabled == true && @path.start_with?("/") && @pilot.any?
  def allows?(reference) = enabled? && @pilot.include?(reference)

  def generate(reference:)
    raise MelotronCodexSaga::Unavailable unless allows?(reference)
    input = ScreenResearchInput.find(@source_key, reference)
    raise MelotronCodexSaga::Unavailable unless input && MediaSource.new.key == @source_key &&
      (!@expected_signature || input.signature == @expected_signature)
    data = { "reference" => reference }
    data["wikidata_qid"] = input.wikidata_qid if input.wikidata_qid
    response = Contract.validate_result(data, @transport.generate(Contract.request(reference: reference, wikidata_qid: data["wikidata_qid"])))
    current = ScreenResearchInput.find(@source_key, reference)
    raise MelotronCodexSaga::Unavailable unless current && current.signature == input.signature && current.wikidata_qid == data["wikidata_qid"]
    response
  end
end
