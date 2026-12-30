# Canonical public IDs corroborate the effective catalogue credit. A manual
# override cannot accidentally inherit an old provider's identity.
class LocalMusicIdentity
  MBID=EmbeddedAudioMetadata::MUSICBRAINZ_ID

  def self.people(entry,role)
    effective=Array(entry.catalog_details.dig(:credits,role))
    manual=entry.manual_metadata.fetch("credits",{}).key?(role)
    provider=manual ? [] : Array(entry.imported_metadata.dig("musicbrainz","credits",role))
    effective.filter_map do |person|
      next unless person.is_a?(Hash) && person["name"].is_a?(String)
      name=person["name"]
      key=MediaText.normalize(name)
      next if key.blank?
      ids=provider.filter_map do |value|
        next unless value.is_a?(Hash) && value["name"].is_a?(String)
        id=value["musicbrainz_id"]
        id.downcase if MediaText.normalize(value["name"])==key && MBID.match?(id.to_s)
      end.uniq
      {"name"=>name,"id"=>(ids.first if ids.one?),"ambiguous"=>ids.size>1}
    end
  end

  def self.artist_ids(entry)
    people(entry,"artist").filter_map { |person| person["id"] }.uniq
  end

  def self.artist_entries(source_key,id)
    return [] unless MBID.match?(id.to_s)
    [MediaCollection.where(source_key:source_key,kind:"album"),MediaItem.where(source_key:source_key,kind:"track")].flat_map do |scope|
      scope.where(<<~SQL.squish,id).order(:id).select { |entry| artist_ids(entry).include?(id) }
        EXISTS (SELECT 1 FROM json_each(catalog_metadata, '$.sources.musicbrainz.credits.artist') AS artist
          WHERE CASE WHEN artist.type = 'object' THEN lower(json_extract(artist.value, '$.musicbrainz_id')) END = ?)
      SQL
    end
  end

  def self.album_group_id(entry)
    return unless entry.kind=="album"
    sources=entry.imported_metadata
    embedded=sources.dig("embedded","release_group_id")
    attempt=entry.catalog_metadata_snapshot.enrichment_attempt("embedded")
    embedded_current=attempt.empty? || !entry.available? || attempt["identity"]==CatalogEnrichmentIdentity.for(entry)
    return embedded.downcase if embedded_current && MBID.match?(embedded.to_s)
    data=sources["musicbrainz"]
    return unless data.is_a?(Hash)
    match=%r{\Ahttps://musicbrainz\.org/(release|release-group)/([0-9a-f-]+)\z}.match(data["url"].to_s)
    return unless match && MBID.match?(match[2])
    id=data["release_group_id"] || (match[2] if match[1]=="release-group")
    return unless MBID.match?(id.to_s)
    return if match[1]=="release-group" && match[2]!=id
    id.downcase
  end

  def self.album_entries(source_key,id)
    return [] unless MBID.match?(id.to_s)
    scope=MediaCollection.where(source_key:source_key,kind:"album")
    scope.where("lower(json_extract(catalog_metadata, '$.sources.embedded.release_group_id')) = ?",id)
      .or(scope.where("lower(json_extract(catalog_metadata, '$.sources.musicbrainz.release_group_id')) = ?",id))
      .or(scope.where("json_extract(catalog_metadata, '$.sources.musicbrainz.url') = ?", "https://musicbrainz.org/release-group/#{id}"))
      .order(:id).select { |entry| album_group_id(entry)==id }
  end
end
