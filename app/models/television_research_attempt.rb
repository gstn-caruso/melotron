require Rails.root.join("lib/melotron_codex_saga/entity_research_telemetry")

class TelevisionResearchAttempt < ApplicationRecord
  scope :blocking, -> { where(state: "running").or(where(state: "failed", blocking_failure: true)) }
  validates :state, inclusion: { in: %w[running completed failed] }
  validates :country, :started_at, presence: true
  validates :country, format: { with: /\A[A-Z]{2}\z/ }
  validate :valid_metrics

  def self.last_observation(country:,cursor:)
    digest, identities = where(country:country,cursor_start:cursor,state:"completed").order(id: :desc).pick(:observation_digest,:observed_identities)
    {"digest"=>digest,"identities"=>identities} if digest
  end

  def finish!(state:, metrics:, blocking_failure: false, cursor_next: nil, observation: nil, now: Time.current)
    details = metrics ? MelotronCodexSaga::EntityResearchTelemetry.validate!(metrics) : {}
    update!(state: state, finished_at: now, cursor_next: cursor_next, observation_digest: observation&.fetch("digest"), observed_identities: observation&.fetch("identities"), blocking_failure: blocking_failure, turn_started: details["turn_started"], tokens: details["tokens"])
  end

  private

  def valid_metrics
    return if tokens.nil?
    unless turn_started == true && MelotronCodexSaga::EntityResearchTelemetry.counters(tokens) == tokens
      errors.add(:tokens, :invalid)
    end
  end
end
