class TelevisionChannel < ApplicationRecord
  scope :enabled, -> { where(enabled: true) }
  validates :official_url, uniqueness: { scope: :country }
  validate :valid_signal

  # The seed key remains stable even if an administrator changes the channel's
  # name, URL, playback type or enabled state. Never overwrite existing rows.
  def self.install_defaults!
    map = TelevisionMap.new
    JSON.parse(Rails.root.join("config/tv/channels.json").read).each do |row|
      signal = TelevisionSignal.from(row, map: map)
      raise ArgumentError, "Invalid bundled television channel" unless signal
      key = Digest::SHA256.hexdigest("#{row.fetch('country')}\0#{row.fetch('official_url')}")
      next if exists?(seed_key: key) || exists?(country: signal.country, official_url: signal.official_url)
      create!(row.merge("seed_key" => key, "enabled" => true))
    end
  end

  def signal(map: TelevisionMap.new)
    row = attributes.slice("country", "name", "official_url", "stream_url", "youtube_id", "official_embed", "authorized")
    %w[stream_url youtube_id official_embed].each { |key| row.delete(key) if row[key].blank? }
    TelevisionSignal.from(row, map: map, local: true)
  end

  private

  def valid_signal
    errors.add(:base, :invalid) unless signal
  end
end
