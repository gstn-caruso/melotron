require Rails.root.join("lib/melotron_codex_saga/bridge_client")
require Rails.root.join("lib/melotron_codex_saga/local_music_relations_protocol")

class LocalMusicRelationsModel
  CONTRACT=MelotronCodexSaga::LocalMusicRelationsProtocol
  def self.pilot = CONTRACT.pilot_references(ENV.fetch("MELOTRON_LOCAL_MUSIC_RELATIONS_PILOT","").split(",").map(&:strip))
  def initialize(path:ENV["MELOTRON_LOCAL_MUSIC_RELATIONS_SOCKET"],enabled:ENV["MELOTRON_LOCAL_MUSIC_RELATIONS_ENABLED"]=="1",pilot:self.class.pilot,transport:nil)
    @path,@enabled,@pilot=path.to_s,enabled,CONTRACT.pilot_references(pilot)
    @transport=transport || MelotronCodexSaga::BridgeClient.new(path:@path)
  end
  def enabled? = @enabled && @path.start_with?("/") && @pilot.any?
  def allows?(reference) = enabled? && @pilot.include?(reference)
  def generate(input)
    raise MelotronCodexSaga::Unavailable unless allows?(input.seed.fetch("ref"))
    request=CONTRACT.request(seed:input.seed,candidates:input.candidates)
    CONTRACT.validate_result(CONTRACT.inventory(request),@transport.generate(request))
  end
end
