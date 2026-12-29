require Rails.root.join("lib/melotron_codex_saga/bridge_client")
require Rails.root.join("lib/melotron_codex_saga/section_protocol")

class CatalogSectionDesignModel
  Unavailable = MelotronCodexSaga::Unavailable
  MODEL = MelotronCodexSaga::SectionProtocol::MODEL

  def initialize(path: ENV["MELOTRON_SECTION_DESIGN_SOCKET"], transport: nil)
    @path = path.to_s.strip
    @transport = transport || MelotronCodexSaga::BridgeClient.new(path: @path)
  end

  def enabled? = @path.start_with?("/")

  def generate(data)
    raise Unavailable unless enabled?

    contract = MelotronCodexSaga::SectionProtocol
    response = @transport.generate(contract.request(data))
    contract.validate_result(data, response)
  end
end
