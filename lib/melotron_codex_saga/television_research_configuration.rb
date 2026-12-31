require "json"

module MelotronCodexSaga
  # One snapshot for queue/recurrence and the Rails model. Readiness of the
  # actual host remains a distinct, fail-closed protocol.
  class TelevisionResearchConfiguration
    attr_reader :countries, :socket

    def initialize(env: ENV, registry: File.expand_path("../../config/tv/countries.json", __dir__))
      @socket = env["MELOTRON_TV_RESEARCH_SOCKET"].to_s
      permitted = JSON.parse(File.read(registry)).map { |country| country.fetch("code") }
      requested = env.fetch("MELOTRON_TV_RESEARCH_COUNTRIES", "").split(",").map(&:strip)
      @countries = if requested.size.between?(1, 12) && requested.uniq.size == requested.size && (requested - permitted).empty?
        requested.freeze
      else
        [].freeze
      end
      @enabled = env["MELOTRON_TV_RESEARCH_ENABLED"] == "1" && @socket.start_with?("/") && @countries.any?
      @automatic = @enabled && env["MELOTRON_TV_RESEARCH_AUTOMATIC"] == "1"
    end

    def enabled? = @enabled
    def automatic? = @automatic
  end
end
