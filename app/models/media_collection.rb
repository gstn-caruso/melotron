class MediaCollection < ApplicationRecord
  include ScreenTitle
  include CatalogMetadata
  include CatalogEntry
  include ManualCatalogMetadata
  include ArtistCredited

  has_many :media_items
  has_many :available_items, ->(collection) { in_source_key(collection.source_key).in_playback_order }, class_name: "MediaItem"
  has_many :collection_favorites, dependent: :delete_all

  def display_synopsis
    return super unless kind == "series" && !manual_metadata.key?("synopsis")

    SeriesSynopsis.new(self).published_description || super
  end

  def representative
    available_items.first
  end
end
