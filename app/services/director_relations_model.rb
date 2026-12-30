require Rails.root.join("lib/melotron_codex_saga/bridge_client")
require Rails.root.join("lib/melotron_codex_saga/director_relations_protocol")

class DirectorRelationsModel
  Contract = MelotronCodexSaga::DirectorRelationsProtocol

  def initialize(path: ENV["MELOTRON_DIRECTOR_RELATIONS_SOCKET"], enabled: ENV["MELOTRON_DIRECTOR_RELATIONS_ENABLED"] == "1",
    pilot: ENV.fetch("MELOTRON_DIRECTOR_RELATIONS_PILOT", "").split(",").map(&:strip), transport: nil)
    @path, @enabled, @pilot = path.to_s, enabled, Contract.pilot_references(pilot)
    @transport = transport || MelotronCodexSaga::BridgeClient.new(path: @path)
  end

  def enabled? = @enabled && @path.start_with?("/") && @pilot.any?

  def identities
    return [] unless enabled?
    @pilot.filter_map do |reference|
      provider, id = reference.split(":", 2)
      ScreenPersonIdentity.parse("provider" => provider, "id" => id)
    end
  end

  def allows?(identity)
    enabled? && @pilot.include?(Contract.reference(identity.attributes))
  end

  def generate(data)
    identity = ScreenPersonIdentity.parse(data["director"])
    raise MelotronCodexSaga::Unavailable unless identity && allows?(identity)

    Contract.validate_result(data, @transport.generate(Contract.request(data)))
  end
end
