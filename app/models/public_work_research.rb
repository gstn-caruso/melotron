require "securerandom"
require Rails.root.join("lib/melotron_codex_saga/music_research_protocol")
require Rails.root.join("lib/melotron_codex_saga/screen_research_protocol")
require Rails.root.join("lib/melotron_codex_saga/director_research_protocol")

# A public dossier is independent of local files and profiles. All kinds use
# the same request claim, token, publication and failure semantics.
class PublicWorkResearch < ApplicationRecord
  MUSIC = MelotronCodexSaga::MusicResearchProtocol
  SCREEN = MelotronCodexSaga::ScreenResearchProtocol
  has_many :attempts, class_name: "PublicWorkResearchAttempt", dependent: :restrict_with_exception
  validates :seed_kind, inclusion: { in: %w[artist movie series episode video saga album director] }
  validates :seed_id, presence: true
  validate :public_identity
  validates :state, inclusion: { in: %w[idle running completed failed] }

  def self.refresh(kind:, seed_id:, model:, signature: nil, now: Time.current, ttl: nil, reviewed_transport_failure: nil)
    reference = kind == "artist" ? seed_id : "#{kind}:#{seed_id}"
    return unless model.enabled? && model.allows?(reference)

    row = create_or_find_by!(seed_kind: kind, seed_id: seed_id)
    attempt = nil
    token = row.with_lock do
      if reviewed_transport_failure
        next unless model.respond_to?(:attempt_metrics)
        previous = row.reviewed_transport_attempt(reviewed_transport_failure)
        next unless previous
        previous.update!(reviewed_at: now, reviewed_failure_code: "invalid_bindings:net_http_response_return")
      else
        next unless row.due?(signature: signature, now: now, ttl: ttl)
      end
      token = SecureRandom.hex(16)
      row.update!(state: "running", attempted_at: now, request_token: token, input_signature: signature)
      attempt = row.attempts.create!(request_token: token, started_at: now) if model.respond_to?(:attempt_metrics)
      token
    end
    return unless token

    begin
      contract, input = row.contract_input
      submitted = true
      response = model.generate(**input.transform_keys(&:to_sym))
      received = true
      value = contract.validate_result(input, response)
      row.with_lock do
        unless row.request_token == token && row.state == "running"
          attempt&.finish!(state: "failed", metrics: model.attempt_metrics)
          next false
        end
        row.update!(state: "completed", result: value, published_at: now, request_token: nil)
        attempt&.finish!(state: "completed", metrics: model.attempt_metrics)
        true
      end
    rescue MelotronCodexSaga::Unavailable => error
      uncertain = if error.is_a?(MelotronCodexSaga::EntityResearchFailure)
        error.uncertain
      else
        submitted && !received
      end
      row.with_lock do
        if row.request_token == token && row.state == "running"
          row.update!(state: "failed", request_token: nil, blocking_failure: kind == "director" && !!uncertain)
        end
        attempt&.finish!(state: "failed", metrics: model.attempt_metrics)
      end
      false
    end
  end

  # Explicit operator attestation of the one diagnosed historical transport
  # defect. The actual failed attempt is retained, annotated and not rewritten.
  # This is never consulted by normal due? or a recurring tick.
  def reviewed_transport_attempt(review)
    return unless state == "failed" && request_token.nil? && input_signature.to_s.start_with?("entity:")
    return unless review.is_a?(Hash) && review.keys.sort == %i[attempt_id diagnostic expected_total_tokens] &&
      review[:diagnostic] == "invalid_bindings" && review[:attempt_id].is_a?(Integer) &&
      review[:expected_total_tokens].is_a?(Integer) && review[:expected_total_tokens].positive?
    previous = attempts.order(:id).last
    return unless previous && previous.id == review[:attempt_id] && previous.state == "failed" &&
      previous.finished_at && !previous.reviewed_at && previous.turn_started == true &&
      previous.tokens.is_a?(Hash) && previous.tokens["totalTokens"] == review[:expected_total_tokens]
    previous
  end

  def due?(signature:, now: Time.current, ttl: nil)
    # Failure may represent uncertain usage. No automatic retries, even after
    # a material change, until an operator verifies and explicitly resets it.
    return false if %w[running failed].include?(state)
    return true unless attempted_at
    if ttl
      return false if attempted_at > now - 1.day
      return input_signature != signature || attempted_at <= now - ttl
    end
    return attempted_at <= now - 1.day if seed_kind == "artist"
    input_signature != signature
  end

  def publication
    return unless published_at && result
    contract, input = contract_input
    contract.validate_result(input, result)
  rescue MelotronCodexSaga::Unavailable
    nil
  end

  def contract_input
    case seed_kind
    when "artist" then [MUSIC, { "artist_id" => seed_id }]
    when "director" then [MelotronCodexSaga::DirectorResearchProtocol, { "reference" => "#{seed_kind}:#{seed_id}" }]
    else [SCREEN, { "reference" => "#{seed_kind}:#{seed_id}" }]
    end
  end

  private

  def public_identity
    valid = case seed_kind
    when "artist" then MUSIC.uuid?(seed_id)
    when "director" then MelotronCodexSaga::DirectorResearchProtocol.reference?("#{seed_kind}:#{seed_id}")
    else SCREEN.reference?("#{seed_kind}:#{seed_id}")
    end
    errors.add(:seed_id, :invalid) unless valid
  end
end
