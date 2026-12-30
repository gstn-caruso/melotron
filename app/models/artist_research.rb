require "securerandom"
require Rails.root.join("lib/melotron_codex_saga/music_research_protocol")

# A public artist dossier can be reused across profiles. No history, profile
# identifiers or local file references are stored here or sent to the agent.
class ArtistResearch < ApplicationRecord
  Contract = MelotronCodexSaga::MusicResearchProtocol
  validates :artist_id, format: { with: Contract::MBID }
  validates :state, inclusion: { in: %w[idle running completed failed] }

  def self.pilot
    Contract.pilot_ids(ENV.fetch("MELOTRON_MUSIC_RESEARCH_PILOT", "").split(",").map(&:strip).reject(&:empty?))
  end

  def self.refresh(artist_id, model: MusicResearchModel.new, now: Time.current)
    return unless model.enabled? && model.allows?(artist_id)

    row = create_or_find_by!(artist_id: artist_id)
    token = row.with_lock do
      # Failure may represent an uncertain paid/included turn. Do not retry
      # automatically; an operator must first verify and explicitly reset.
      next if %w[running failed].include?(row.state) || row.attempted_at && row.attempted_at > now - 1.day
      token = SecureRandom.hex(16)
      row.update!(state: "running", attempted_at: now, request_token: token)
      token
    end
    return unless token

    begin
      value = Contract.validate_result({ "artist_id" => artist_id }, model.generate(artist_id: artist_id))
      row.with_lock do
        next false unless row.request_token == token && row.state == "running"
        row.update!(state: "completed", result: value, published_at: now, request_token: nil)
      end
    rescue MelotronCodexSaga::Unavailable
      row.with_lock { row.update!(state: "failed", request_token: nil) if row.request_token == token && row.state == "running" }
      false
    end
  end

  def publication
    return unless published_at && result
    Contract.validate_result({ "artist_id" => artist_id }, result)
  rescue MelotronCodexSaga::Unavailable
    nil
  end
end
