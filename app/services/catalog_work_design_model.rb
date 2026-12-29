require Rails.root.join("lib/melotron_codex_saga/bridge_client")
require Rails.root.join("lib/melotron_codex_saga/work_protocol")

# Explicit opt-in for a tiny work pilot; the host independently verifies the
# same reference and quota before invoking the fixed Sol model.
class CatalogWorkDesignModel
  Unavailable = MelotronCodexSaga::Unavailable
  MODEL = MelotronCodexSaga::WorkProtocol::MODEL

  def initialize(path: ENV["MELOTRON_WORK_DESIGN_SOCKET"], enabled: ENV["MELOTRON_WORK_DESIGN_ENABLED"] == "1",
    pilot: CatalogWorkDesign.pilot, transport: nil)
    @path = path.to_s.strip
    @enabled = enabled
    @pilot = MelotronCodexSaga::WorkProtocol.pilot_references(pilot)
    @transport = transport || MelotronCodexSaga::BridgeClient.new(path: @path)
  end

  def enabled? = @enabled == true && @path.start_with?("/") && @pilot.any?

  def generate(reference:, locale:, inventory:)
    raise Unavailable unless enabled? && @pilot.include?(reference)

    contract = MelotronCodexSaga::WorkProtocol
    envelope = contract.request(reference: reference, locale: locale, inventory: inventory)
    contract.validate_result(contract.inventory(envelope), @transport.generate(envelope))
  end
end
