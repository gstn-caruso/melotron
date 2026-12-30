require Rails.root.join("lib/melotron_codex_saga/bridge_client")
require Rails.root.join("lib/melotron_codex_saga/screen_research_protocol")

class ScreenResearchModel
  Contract = MelotronCodexSaga::ScreenResearchProtocol

  def self.pilot
    Contract.pilot_ids(ENV.fetch("MELOTRON_SCREEN_RESEARCH_PILOT", "").split(",").map(&:strip).reject(&:empty?))
  end

  def initialize(path: ENV["MELOTRON_SCREEN_RESEARCH_SOCKET"], enabled: ENV["MELOTRON_SCREEN_RESEARCH_ENABLED"] == "1",
    pilot: self.class.pilot, transport: nil)
    @path, @enabled = path.to_s.strip, enabled
    @pilot = Contract.pilot_ids(pilot)
    @transport = transport || MelotronCodexSaga::BridgeClient.new(path: @path)
  end

  def enabled? = @enabled == true && @path.start_with?("/") && @pilot.any?
  def allows?(reference) = enabled? && @pilot.include?(reference)

  def generate(reference:)
    raise MelotronCodexSaga::Unavailable unless allows?(reference)
    Contract.validate_result({ "reference" => reference }, @transport.generate(Contract.request(reference: reference)))
  end
end
