class CatalogSagaMember < ApplicationRecord
  ROLES = %w[series episode movie ova extra].freeze
  DECISIONS = %w[auto included excluded].freeze

  belongs_to :catalog_saga
  belongs_to :media_item, optional: true
  belongs_to :media_collection, class_name: "CatalogGroup", optional: true

  validates :role, inclusion: { in: ROLES }
  validates :decision, inclusion: { in: DECISIONS }
  validates :evidence, presence: true
  validate :valid_entry

  def entry
    media_item || media_collection
  end

  def reference
    media_item_id ? "item:#{media_item_id}" : "collection:#{media_collection_id}"
  end

  # The editor needs the kind of verified provenance, not the stable
  # relation key (in particular, never a local set label or its hash).
  def editorial_evidence
    case evidence
    when /\Awikidata:Q[1-9]\d{0,14}\z/
      "verified_wikidata_franchise" if role.in?(%w[movie series])
    when /\Anfo:[0-9a-f]{64}\z/
      "declared_nfo_movie_set" if role == "movie"
    when "series_root", "same_root_movie", "explicit_ova_folder", "explicit_extra_folder", "series_membership", "manual"
      evidence
    end
  end

  def visible?
    decision != "excluded" && entry&.available? && entry.source_key == catalog_saga.source_key
  end

  def self.role_allowed?(role, entry)
    case role
    when "series" then entry.is_a?(CatalogGroup) && entry.kind == "series"
    when "episode" then entry.is_a?(MediaItem) && entry.kind == "episode"
    when "movie" then entry.is_a?(MediaItem) && entry.kind == "movie"
    when "ova", "extra" then entry.is_a?(MediaItem) && %w[movie episode video].include?(entry.kind)
    else false
    end
  end

  private

  def valid_entry
    if (media_item_id.present? == media_collection_id.present?) || !entry ||
      entry.source_key != catalog_saga&.source_key || !self.class.role_allowed?(role, entry)
      errors.add(:base, :invalid)
    end
  end
end
