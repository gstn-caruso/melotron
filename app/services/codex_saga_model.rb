require Rails.root.join("lib/melotron_codex_saga/bridge_client")
require Rails.root.join("lib/melotron_codex_saga/context_protocol")

class CodexSagaModel
  Unavailable = MelotronCodexSaga::Unavailable

  def initialize(path: ENV["MELOTRON_SAGA_CODEX_SOCKET"], transport: nil)
    @path = path.to_s.strip
    @transport = transport || MelotronCodexSaga::BridgeClient.new(path: @path)
  end

  def enabled?
    @path.present?
  end

  def generate(prompt:, schema:, seed:)
    raise Unavailable unless enabled?
    envelope = MelotronCodexSaga::Protocol.request(prompt: prompt, schema: schema)
    result = @transport.generate(envelope)
    MelotronCodexSaga::Protocol.validate_result(envelope.fetch("inventory"), result)
  end
  def generate_context(reference:, inventory:)
    raise Unavailable unless enabled? && CatalogDescriptionsPolicy.enabled?

    contract = MelotronCodexSaga::ContextProtocol
    envelope = contract.request(reference: reference, inventory: JSON.parse(JSON.generate(inventory)))
    data = contract.inventory(envelope)
    raise Unavailable unless contract.authorized?(data, CatalogDescriptionsPolicy.pilot)

    contract.validate_result(data, @transport.generate(envelope))
  end

end
