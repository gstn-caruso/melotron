class ConcertKeyAlias < ApplicationRecord
  class InvalidRename < StandardError; end
  KEY = /\Aconcert-[0-9a-f]{64}\z/

  belongs_to :media_item
  validates :source_key, presence: true
  validates :legacy_key, :canonical_key, format: { with: KEY }
  validates :legacy_key, uniqueness: { scope: :source_key }
  validate :matching_source

  # Invoked explicitly by an offline, verified rename; never from a GET or a scan.
  # The caller captures the before-group and verifies the physical rename and the
  # resulting scan in the same maintenance transaction. Group members and order
  # must stay identical. Do not guess aliases from similar filenames.
  def self.record_verified_rename!(before:, after:, catalog:)
    source = before.first_video.source_key
    validate_rename!(before, after, catalog, source)
    transaction(requires_new: true) do
      aliases = where(source_key: source)
      previous = aliases.find_by(legacy_key: before.identity)
      if previous
        unless previous.canonical_key == after.identity && after.known_video_ids.include?(previous.media_item_id)
          raise InvalidRename, "legacy key belongs to another rename"
        end
        next previous
      end
      raise InvalidRename, "target is already an alias" if aliases.exists?(legacy_key: after.identity)

      predecessors = aliases.where(canonical_key: before.identity).to_a
      unless predecessors.all? { |entry| after.known_video_ids.include?(entry.media_item_id) }
        raise InvalidRename, "alias membership changed"
      end

      mapping = ([before.identity] + predecessors.map(&:legacy_key)).index_with { after.identity }
      FavoriteAndRecommendationReferences.new(source, after, mapping).remap!
      predecessors.each { |entry| entry.update!(canonical_key: after.identity) }
      create!(source_key: source, legacy_key: before.identity, canonical_key: after.identity, media_item: after.first_video)
    end
  end

  def self.validate_rename!(before, after, catalog, source)
    unless KEY.match?(before.identity) && KEY.match?(after.identity) && before.identity != after.identity &&
      before.known_video_ids.present? && before.known_video_ids == after.known_video_ids &&
      before.video_ids == after.video_ids &&
      before.recordings.all? { |recording| recording.video.source_key == source } &&
      after.recordings.all? { |recording| recording.video.source_key == source } &&
      !catalog.canonical_find(before.identity) && catalog.canonical_find(after.identity) == after &&
      MediaItem.where(source_key: source, id: after.known_video_ids).count == after.known_video_ids.size
      raise InvalidRename, "unverified or changed concert identity"
    end
  end
  private_class_method :validate_rename!

  class FavoriteAndRecommendationReferences
    def initialize(source, concert, mapping)
      @source, @concert, @mapping = source, concert, mapping
    end

    def remap!
      favorites = ConcertFavorite.joins(:media_item).where(media_items: { source_key: @source })
      affected = favorites.where(concert_key: @mapping.keys).to_a
      affected.group_by(&:profile_id).each do |profile_id, entries|
        unless entries.one? && @concert.known_video_ids.include?(entries.first.media_item_id) &&
          !favorites.exists?(profile_id: profile_id, concert_key: @concert.identity)
          raise InvalidRename, "ambiguous concert favorite"
        end
        entries.first.update!(concert_key: @concert.identity)
      end

      CatalogRecommendation.where(source_key: @source).find_each do |recommendation|
        data = recommendation.selections
        next unless data["concerts"]

        updated = data["concerts"].map do |type, key|
          [type, type == "concert" ? @mapping.fetch(key, key) : key]
        end.uniq
        recommendation.update!(selections: data.merge("concerts" => updated)) if updated != data["concerts"]
      end
    end
  end

  private_constant :FavoriteAndRecommendationReferences

  private

  def matching_source
    errors.add(:media_item, :invalid) unless media_item&.source_key == source_key
  end
end
