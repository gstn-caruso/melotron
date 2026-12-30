# Profile-specific taste signals stay local. Use only exact singular
# MusicBrainz artist credits in current catalogue metadata.
class MusicRecommendationSeeds
  Seed = Data.define(:artist_id, :name, :reason)
  PRIORITY = { "favorite" => 3, "completed" => 2, "played" => 1 }.freeze
  LIMIT = 3

  def initialize(profile, source)
    @profile, @source = profile, source
  end

  def seeds
    candidates.filter_map { |entry, reason| seed(entry, reason) }
      .sort_by { |candidate| -PRIORITY.fetch(candidate.reason) }.uniq(&:artist_id).first(LIMIT)
  end

  # Explicit bounded migration of old source identities. No GET calls this.
  def resolve_missing(allowed:, resolver:)
    candidates.reject { |entry, _| self.class.artist_for(entry) }
      .select { |entry, _| entry.imported_metadata.dig("musicbrainz", "url").present? && entry.display_artist.present? }
      .uniq { |entry, _| entry.imported_metadata.dig("musicbrainz", "url") }.first(LIMIT).each do |entry, _|
        resolver.bind(entry, allowed: allowed)
      end
  end

  private def candidates
    albums = MediaCollection.in_source(@source).where(kind: "album")
    tracks = MediaItem.in_source(@source).where(kind: "track").includes(:media_collection)
    album_favorites = @profile.collection_favorites.where(media_collection_id: albums.select(:id))
      .order(id: :desc).limit(40).includes(:media_collection)
    activities = @profile.media_activities.where(media_item_id: tracks.select(:id))
      .where("favorite = ? OR played_at IS NOT NULL", true).order(favorite: :desc, played_at: :desc, id: :desc)
      .limit(80).includes(media_item: :media_collection)
    entries = album_favorites.map { |favorite| [favorite.media_collection, "favorite"] }
    entries += activities.flat_map do |activity|
      item = activity.media_item
      reason = activity.favorite? ? "favorite" : activity.completed? ? "completed" : "played"
      album = item.media_collection
      rows = [[item, reason]]
      rows.unshift([album, reason]) if album&.kind == "album" && album.source_key == @source.key && album.available?
      rows
    end
    entries.sort_by { |_, reason| -PRIORITY.fetch(reason) }.uniq { |entry, _| [entry.class, entry.id] }
  end

  def self.artist_for(entry)
    credit = entry.imported_metadata.dig("musicbrainz", "credits", "artist")
    return unless credit.is_a?(Array) && credit.one? && credit.first.is_a?(Hash)
    artist = credit.first
    id, name = artist.values_at("musicbrainz_id", "name")
    return unless id.is_a?(String) && EmbeddedAudioMetadata::MUSICBRAINZ_ID.match?(id) && name.is_a?(String) &&
      MediaText.normalize(entry.display_artist).present? && MediaText.normalize(entry.display_artist) == MediaText.normalize(name)

    [id.downcase, name]
  end

  private

  def seed(entry, reason)
    identity = self.class.artist_for(entry)
    Seed.new(*identity, reason) if identity
  end
end
