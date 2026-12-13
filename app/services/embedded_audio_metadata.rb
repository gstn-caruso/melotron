class EmbeddedAudioMetadata
  CREDIT_TAGS = { "performer" => %w[performer musicians], "conductor" => %w[conductor],
    "composer" => %w[composer], "arranger" => %w[arranger], "producer" => %w[producer],
    "director" => %w[director musicdirector] }.freeze
  MUSICBRAINZ_ID = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i

  def initialize(tracks)
    @albums = Hash.new { |hash, key| hash[key] = [] }
    @tracks = {}
    rows = MediaFileMetadata.joins(:media_item).merge(tracks).where(<<~SQL)
      media_file_metadata.byte_size = media_items.byte_size
      AND media_file_metadata.file_modified_at = media_items.file_modified_at
    SQL
    rows.pluck("media_items.media_collection_id", "media_items.id",
      Arel.sql("json_extract(media_file_metadata.data, '$.format.tags')")).each do |album_id, track_id, json|
      next unless json

      tags = JSON.parse(json).transform_keys { |key| key.downcase.delete("_ ") }
      if album_id
        @albums[album_id] << tags
      else
        @tracks[track_id] = [tags]
      end
    end
  end

  def for(entry)
    tags = entry.kind == "album" ? @albums[entry.id] : @tracks.fetch(entry.id, [])
    return {} if tags.empty?

    id_key = entry.kind == "album" ? "musicbrainzalbumid" : "musicbrainztrackid"
    ids = tags.pluck(id_key).uniq.grep(MUSICBRAINZ_ID)
    groups = tags.pluck("musicbrainzreleasegroupid").uniq.grep(MUSICBRAINZ_ID) if entry.kind == "album"
    credits = CREDIT_TAGS.transform_values do |keys|
      names = tags.flat_map { |track| track.values_at(*keys) }.flat_map { |tag| values(tag) }.uniq
      names.map { |name| { "name" => name } }
    end
    { "musicbrainz_id" => (ids.first if ids.one?), "release_group_id" => (groups.first if groups&.one?),
      "genres" => tags.flat_map { |track| values(track["genre"]) }.uniq,
      "tags" => tags.flat_map { |track| values(track["mood"]) }.uniq, "credits" => credits }.compact
  end

  private

  def values(tag)
    tag.to_s.split(";").map(&:squish).reject(&:empty?)
  end
end
