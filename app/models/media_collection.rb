class MediaCollection < ApplicationRecord
  include ScreenTitle
  include CatalogMetadata
  include ArtistCredited

  has_many :media_items
  has_many :collection_favorites, dependent: :delete_all

  scope :in_source, ->(source) { where(source_key: source.key, available: true) }
  scope :matching, ->(query) { where("search_text LIKE ?", "%#{sanitize_sql_like(MediaText.normalize(query))}%") }

  def representative
    media_items.where(available: true).in_playback_order.first
  end
end
