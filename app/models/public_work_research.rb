require "securerandom"
require Rails.root.join("lib/melotron_codex_saga/music_research_protocol")
require Rails.root.join("lib/melotron_codex_saga/screen_research_protocol")

# A public dossier is independent of local files and profiles. All kinds use
# the same request claim, token, publication and failure semantics.
class PublicWorkResearch < ApplicationRecord
  MUSIC = MelotronCodexSaga::MusicResearchProtocol
  SCREEN = MelotronCodexSaga::ScreenResearchProtocol
  has_many :attempts, class_name: "PublicWorkResearchAttempt", dependent: :restrict_with_exception
  validates :seed_kind, inclusion: { in: %w[artist movie series episode video saga album] }
  validates :seed_id, presence: true
  validate :public_identity
  validates :state, inclusion: { in: %w[idle running completed failed] }

  def self.refresh(kind:, seed_id:, model:, signature: nil, now: Time.current, ttl: nil)
    reference = kind == "artist" ? seed_id : "#{kind}:#{seed_id}"
    return unless model.enabled? && model.allows?(reference)

    row = create_or_find_by!(seed_kind: kind, seed_id: seed_id)
    attempt = nil
    token = row.with_lock do
      next unless row.due?(signature: signature, now: now, ttl: ttl)
      token = SecureRandom.hex(16)
      row.update!(state: "running", attempted_at: now, request_token: token, input_signature: signature)
      attempt = row.attempts.create!(request_token: token, started_at: now) if model.respond_to?(:attempt_metrics)
      token
    end
    return unless token

    begin
      contract, input = row.contract_input
      value = contract.validate_result(input, model.generate(**input.transform_keys(&:to_sym)))
      row.with_lock do
        unless row.request_token == token && row.state == "running"
          attempt&.finish!(state: "failed", metrics: model.attempt_metrics)
          next false
        end
        row.update!(state: "completed", result: value, published_at: now, request_token: nil)
        attempt&.finish!(state: "completed", metrics: model.attempt_metrics)
        true
      end
    rescue MelotronCodexSaga::Unavailable
      row.with_lock do
        row.update!(state: "failed", request_token: nil) if row.request_token == token && row.state == "running"
        attempt&.finish!(state: "failed", metrics: model.attempt_metrics)
      end
      false
    end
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
    seed_kind == "artist" ? [MUSIC, { "artist_id" => seed_id }] : [SCREEN, { "reference" => "#{seed_kind}:#{seed_id}" }]
  end

  private

  def public_identity
    valid = seed_kind == "artist" ? MUSIC.uuid?(seed_id) : SCREEN.reference?("#{seed_kind}:#{seed_id}")
    errors.add(:seed_id, :invalid) unless valid
  end
end
