require_relative "protocol"

module MelotronCodexSaga
  # Only official numeric counters from the single owned ephemeral turn.
  # Unknown is null, not an estimate or an invented zero.
  module EntityResearchTelemetry
    KEYS = %w[inputTokens cachedInputTokens outputTokens reasoningOutputTokens totalTokens].freeze
    MAX_COUNTER = 1_000_000_000_000
    module_function

    def counters(value)
      return unless value.is_a?(Hash)
      selected = value.slice(*KEYS)
      return unless Protocol.exact_keys?(selected, KEYS) &&
        selected.values.all? { |number| number.is_a?(Integer) && number.between?(0, MAX_COUNTER) }
      selected
    end

    def validate!(attempt)
      raise Unavailable unless Protocol.exact_keys?(attempt, %w[turn_started tokens]) &&
        [true, false].include?(attempt["turn_started"]) &&
        (attempt["tokens"].nil? || (attempt["turn_started"] && counters(attempt["tokens"]) == attempt["tokens"]))
      attempt
    end
  end

  class EntityResearchFailure < Unavailable
    attr_reader :attempt, :uncertain, :cooldown

    def initialize(attempt, uncertain:, cooldown: nil)
      @attempt = EntityResearchTelemetry.validate!(attempt)
      raise Unavailable unless [true, false].include?(uncertain) && (cooldown.nil? || cooldown.is_a?(ProviderCooldown))
      raise Unavailable if uncertain && !attempt["turn_started"]
      @uncertain, @cooldown = uncertain, cooldown
      super("Catalog entity research failed")
    end
  end
end
