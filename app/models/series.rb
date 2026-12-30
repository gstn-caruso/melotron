require "uri"

class Series < CatalogGroup
  DISTRIBUTIONS = %w[ova oad ona].freeze

  before_save :allocate_series_slug, if: -> { new_record? || series_slug.nil? }

  def self.sti_name = "series"

  def self.distribution_source?(url)
    return false unless url.is_a?(String) && url.bytesize <= 2048 && url.valid_encoding?
    uri = URI.parse(url)
    uri.is_a?(URI::HTTPS) && uri.host.present? && uri.userinfo.nil?
  rescue URI::InvalidURIError
    false
  end

  def declared_release? = distribution.present?

  def episodes
    available_items.where(kind: "episode")
  end

  def display_synopsis
    return super if manual_metadata.key?("synopsis")

    SeriesSynopsis.new(self).published_description || super
  end

  private

  def allocate_series_slug
    self.series_slug = SeriesSlug.allocate(self)
  end

  def valid_distribution
    return if distribution.nil? && distribution_source_url.nil?
    errors.add(:distribution, :invalid) unless DISTRIBUTIONS.include?(distribution) && self.class.distribution_source?(distribution_source_url)
  end
end
