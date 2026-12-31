require Rails.root.join("lib/melotron_codex_saga/bridge_client")
require Rails.root.join("lib/melotron_codex_saga/television_research_protocol")
require Rails.root.join("lib/melotron_codex_saga/television_research_configuration")

class TelevisionResearchModel
  Contract = MelotronCodexSaga::TelevisionResearchProtocol
  attr_reader :attempt_metrics

  Configuration = MelotronCodexSaga::TelevisionResearchConfiguration

  def self.enabled? = Configuration.new.enabled?
  def self.countries = Configuration.new.countries

  def initialize(configuration: Configuration.new, transport: nil, status_transport: nil)
    @configuration = configuration
    @transport = transport || MelotronCodexSaga::BridgeClient.new(path: configuration.socket)
    @status_transport = status_transport || MelotronCodexSaga::BridgeClient.new(path: configuration.socket, timeout: 5)
  end

  def enabled? = @configuration.enabled?
  def automatic? = @configuration.automatic?
  def countries = @configuration.countries
  def allows?(country) = enabled? && countries.include?(country)

  def ready_countries(requested:)
    allowed = requested.select { |country| allows?(country) }
    return [] if allowed.empty?
    request = Contract.status_request(countries: allowed)
    Contract.validate_status({"countries"=>allowed}, @status_transport.generate(request))
  rescue MelotronCodexSaga::Unavailable
    []
  end

  def generate(country:, cursor: nil, known: [], observed: nil)
    @attempt_metrics = nil
    raise MelotronCodexSaga::Unavailable unless allows?(country)
    request = Contract.request(country: country, cursor: cursor, known: known, observed: observed)
    receipt = Contract.validate_receipt(Contract.inventory(request), @transport.generate(request))
    @attempt_metrics = receipt.fetch("attempt")
    receipt.fetch("publication")
  rescue MelotronCodexSaga::EntityResearchFailure => error
    @attempt_metrics = error.attempt
    raise
  end
end
