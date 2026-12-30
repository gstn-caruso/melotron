require Rails.root.join("lib/melotron_codex_saga/bridge_client")
require Rails.root.join("lib/melotron_codex_saga/music_research_protocol")

class MusicResearchModel
  Contract = MelotronCodexSaga::MusicResearchProtocol

  def initialize(path: ENV["MELOTRON_MUSIC_RESEARCH_SOCKET"], enabled: ENV["MELOTRON_MUSIC_RESEARCH_ENABLED"] == "1",
    pilot: ArtistResearch.pilot, transport: nil)
    @path, @enabled = path.to_s.strip, enabled
    @pilot = Contract.pilot_ids(pilot)
    @transport = transport || MelotronCodexSaga::BridgeClient.new(path: @path)
  end

  def enabled? = @enabled == true && @path.start_with?("/") && @pilot.any?
  def allows?(id) = enabled? && @pilot.include?(id)

  def generate(artist_id:)
    raise MelotronCodexSaga::Unavailable unless allows?(artist_id)
    Contract.validate_result({ "artist_id" => artist_id }, @transport.generate(Contract.request(artist_id: artist_id)))
  end
end
