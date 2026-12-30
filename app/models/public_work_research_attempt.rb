require Rails.root.join("lib/melotron_codex_saga/entity_research_telemetry")

# One general-research request, with null meaning not reported. No prompt,
# credentials, response text or provider account identifier is retained.
class PublicWorkResearchAttempt < ApplicationRecord
  belongs_to :public_work_research
  validates :request_token, presence: true, uniqueness: true
  validates :state, inclusion: { in: %w[running completed failed] }
  validates :started_at, presence: true
  validate :valid_metrics

  def finish!(state:, metrics:, now: Time.current)
    attributes = metrics ? MelotronCodexSaga::EntityResearchTelemetry.validate!(metrics) : {}
    update!(state: state, finished_at: now, turn_started: attributes["turn_started"], tokens: attributes["tokens"])
  end

  private

  def valid_metrics
    return if tokens.nil?
    unless turn_started == true && MelotronCodexSaga::EntityResearchTelemetry.counters(tokens) == tokens
      errors.add(:tokens, :invalid)
    end
  end
end
