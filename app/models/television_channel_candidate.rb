require Rails.root.join("lib/melotron_codex_saga/television_research_protocol")

class TelevisionChannelCandidate < ApplicationRecord
  Contract = MelotronCodexSaga::TelevisionResearchProtocol
  scope :pending, -> { where(state: "pending") }
  validates :state, inclusion: { in: %w[pending dismissed reviewed registered] }
  validate :valid_evidence

  def self.record!(row, map:)
    raise MelotronCodexSaga::Unavailable unless Contract.candidate?(row, country: row["country"]) &&
      TelevisionSignal.from(row.slice("country", "name", "official_url"), map: map)

    # Suggestions can describe an existing channel, but never modify it.
    # An already configured identical video is not a new suggestion.
    return if row["provider"] == "youtube_video" && TelevisionChannel.exists?(country: row["country"],
      official_url: row["official_url"], youtube_id: row["provider_id"])
    find_or_create_by!(row.slice("country", "provider", "provider_id")) do |candidate|
      candidate.assign_attributes(row)
    end
  end

  def video_reference? = provider == "youtube_video"

  def existing_channel
    TelevisionChannel.find_by(country: country, official_url: official_url)
  end

  def registered_by?(channel)
    channel.country == country && channel.official_url == official_url &&
      (!video_reference? || channel.youtube_id == provider_id && channel.authorized?)
  end

  def register_if_matches!(channel)
    registered_by?(channel) && decide_pending!("registered")
  end

  def dismiss! = decide_pending!("dismissed")
  def reviewed! = decide_pending!("reviewed")

  def review_attributes
    attributes.slice("country", "name", "official_url").merge("youtube_id" => (provider_id if video_reference?), "enabled" => false, "authorized" => false)
  end

  def provider_url
    video_reference? ? "https://www.youtube.com/watch?v=#{provider_id}" : "https://www.youtube.com/channel/#{provider_id}"
  end

  private

  def decide_pending!(decision)
    self.class.pending.where(id: id).update_all(state: decision, updated_at: Time.current) == 1
  end

  def valid_evidence
    row = attributes.slice("country", "qid", "name", "official_url", "provider", "provider_id", "source_url")
    errors.add(:base, :invalid) unless Contract.candidate?(row, country: country) &&
      TelevisionSignal.from(row.slice("country", "name", "official_url"), map: TelevisionMap.new)
  end
end
