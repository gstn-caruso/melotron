# Resolve one exact credited artist from a current MusicBrainz work identity.
# No fuzzy artist search, profile history or local paths leave the application.
class MusicBrainzRecommendationArtists
  Artist = Data.define(:id, :name)
  MBID = EmbeddedAudioMetadata::MUSICBRAINZ_ID
  WORK = %r{\Ahttps://musicbrainz\.org/(release|release-group|recording)/([0-9a-f-]{36})\z}i

  def initialize(client = CatalogMetadataClient.new)
    @client = client
  end

  def bind(entry, allowed:)
    snapshot = entry.catalog_metadata_snapshot
    source = snapshot.source("musicbrainz")
    work, local_name = source["url"], entry.display_artist
    identity = entry.catalog_identity
    artist = resolve(work, name: local_name)
    return unless artist && allowed.include?(artist.id)

    entry.with_lock do
      current = entry.catalog_metadata_snapshot
      data = current.source("musicbrainz")
      next unless entry.available? && entry.catalog_identity == identity && entry.display_artist == local_name &&
        data["url"] == work && data == source
      credit = data.dig("credits", "artist")
      next unless credit.is_a?(Array) && credit.one? && credit.first.is_a?(Hash) &&
        MediaText.normalize(credit.first["name"]) == MediaText.normalize(local_name)
      next if credit.first["musicbrainz_id"].present?

      credits = data.fetch("credits").merge("artist" => [credit.first.merge("musicbrainz_id" => artist.id)])
      entry.update_columns(catalog_metadata: current.amending("musicbrainz", data.merge("credits" => credits)))
      artist
    end
  end

  def resolve(work, name:)
    match = WORK.match(work.to_s)
    return unless match && MBID.match?(match[2])

    data = @client.get("https://musicbrainz.org/ws/2/#{match[1].downcase}/#{match[2].downcase}", fmt: "json", inc: "artist-credits")
    return unless data.is_a?(Hash) && data["id"] == match[2].downcase
    credits = data["artist-credit"]
    return unless credits.is_a?(Array) && credits.one? && credits.first.is_a?(Hash)
    credit = credits.first
    artist = credit["artist"]
    return unless artist.is_a?(Hash) && MBID.match?(artist["id"].to_s) && artist["name"].is_a?(String) &&
      [credit["name"], artist["name"]].compact.any? { |candidate| MediaText.normalize(candidate) == MediaText.normalize(name) }

    Artist.new(artist.fetch("id").downcase, artist.fetch("name"))
  end
end
