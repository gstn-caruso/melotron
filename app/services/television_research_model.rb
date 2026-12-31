require Rails.root.join("lib/melotron_codex_saga/bridge_client")
require Rails.root.join("lib/melotron_codex_saga/television_research_protocol")

class TelevisionResearchModel
  Contract = MelotronCodexSaga::TelevisionResearchProtocol
  attr_reader :attempt_metrics

  def self.enabled?
    ENV["MELOTRON_TV_RESEARCH_ENABLED"] == "1" &&
      ENV["MELOTRON_TV_RESEARCH_SOCKET"].to_s.start_with?("/") && countries.any?
  end

  def self.countries
    requested = ENV.fetch("MELOTRON_TV_RESEARCH_COUNTRIES", "").split(",").map(&:strip)
    map = TelevisionMap.new
    return [] unless requested.size.between?(1, 12) && requested.uniq.size == requested.size && requested.all? { |code| map.country(code) }
    requested
  end

  def initialize(transport: nil)
    @countries = self.class.countries
    @enabled = ENV["MELOTRON_TV_RESEARCH_ENABLED"] == "1" && ENV["MELOTRON_TV_RESEARCH_SOCKET"].to_s.start_with?("/") && @countries.any?
    @transport = transport || MelotronCodexSaga::BridgeClient.new(path: ENV["MELOTRON_TV_RESEARCH_SOCKET"])
  end

  def enabled? = @enabled
  def countries = @countries
  def allows?(country) = enabled? && countries.include?(country)

  def generate(country:)
    @attempt_metrics = nil
    raise MelotronCodexSaga::Unavailable unless allows?(country)
    request = Contract.request(country: country)
    receipt = Contract.validate_receipt({"country"=>country}, @transport.generate(request))
    @attempt_metrics = receipt.fetch("attempt")
    receipt.fetch("publication")
  rescue MelotronCodexSaga::EntityResearchFailure => error
    @attempt_metrics = error.attempt
    raise
  end
end
