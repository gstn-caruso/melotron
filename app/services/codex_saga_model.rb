require Rails.root.join("lib/melotron_codex_saga/bridge_client")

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
end
