class StremioAddon < ApplicationRecord
  scope :active, -> { where(enabled: true, authorized: true).order(:name, :id) }
  validates :name, presence: true, length: { maximum: 100 }
  validates :manifest_url, presence: true, uniqueness: true
  validate :approved_endpoint

  def protocol
    StremioProtocol.new(manifest_url, video_origin, transport: Rails.configuration.x.stremio_transport || StremioTransport.new)
  end

  private

  def approved_endpoint
    uri = StremioEndpoint.parse(manifest_url)
    errors.add(:manifest_url, :invalid) unless uri&.path&.end_with?("/manifest.json")
    if video_origin.present?
      video = StremioEndpoint.parse(video_origin)
      errors.add(:video_origin, :invalid) unless video && StremioEndpoint.origin(video) == video_origin
    end
    errors.add(:authorized, :accepted) if enabled? && !authorized?
  end
end
