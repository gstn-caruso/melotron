require "uri"

class MediaCollection < ApplicationRecord
  DISTRIBUTIONS = %w[ova oad ona].freeze
  include ScreenTitle
  include CatalogMetadata
  include CatalogEntry
  include ManualCatalogMetadata
  include ArtistCredited

  has_many :media_items
  has_many :available_items, ->(collection) { in_source_key(collection.source_key).in_playback_order }, class_name: "MediaItem"
  has_many :collection_favorites, dependent: :delete_all

  before_save :allocate_series_slug, if: -> { kind == "series" && (new_record? || series_slug.nil?) }

  validates :distribution, inclusion: { in: DISTRIBUTIONS }, allow_nil: true
  validate :valid_distribution

  def self.distribution_source?(url)
    return false unless url.is_a?(String) && url.bytesize <= 2048 && url.valid_encoding?
    uri = URI.parse(url)
    uri.is_a?(URI::HTTPS) && uri.host.present? && uri.userinfo.nil?
  rescue URI::InvalidURIError
    false
  end

  def declared_release? = distribution.present?

  def display_synopsis
    return super unless kind == "series" && !manual_metadata.key?("synopsis")

    SeriesSynopsis.new(self).published_description || super
  end

  def representative
    available_items.first
  end

  private

  def allocate_series_slug
    self.series_slug = SeriesSlug.allocate(self)
  end

  def valid_distribution
    return if distribution.nil? && distribution_source_url.nil?
    errors.add(:distribution, :invalid) unless kind == "series" && DISTRIBUTIONS.include?(distribution) && self.class.distribution_source?(distribution_source_url)
  end
end
