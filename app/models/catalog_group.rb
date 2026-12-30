# Storage root for typed catalog works whose members are indexed media files.
# The discriminator and table remain unchanged so imports, IDs and legacy
# references survive. Product code should use Album or Series when it knows
# which kind of work it is handling.
class CatalogGroup < ApplicationRecord
  self.table_name = "media_collections"
  self.inheritance_column = :kind

  include ScreenTitle
  include CatalogMetadata
  include CatalogEntry
  include ManualCatalogMetadata
  include ArtistCredited

  has_many :media_items, foreign_key: :media_collection_id
  has_many :available_items, ->(group) { in_source_key(group.source_key).in_playback_order },
    class_name: "MediaItem", foreign_key: :media_collection_id
  has_many :collection_favorites, foreign_key: :media_collection_id, dependent: :delete_all

  validates :kind, inclusion: { in: %w[album series] }
  validate :valid_distribution

  def self.sti_class_for(name)
    case name
    when "album" then Album
    when "series" then Series
    else raise ActiveRecord::SubclassNotFound, "Unknown catalog group kind"
    end
  end

  # The old form/DOM identifier is part of existing Turbo and route contracts.
  def self.model_name
    @model_name ||= ActiveModel::Name.new(self, nil, "MediaCollection")
  end

  def representative = available_items.first
  def declared_release? = false

  private

  def valid_distribution
    errors.add(:distribution, :invalid) if distribution.present? || distribution_source_url.present?
  end
end
