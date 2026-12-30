# Daily lookup only sends verified public screen identifiers. Existing local
# filename hints and ambiguous candidates are not authority for new enrichment.
class CatalogEnrichmentIdentity
  def self.screen(entry)
    return unless %w[movie series episode video].include?(entry.kind)

    id = entry.manually_confirmed_imdb_id || entry.official_imdb_match&.imdb_id
    return unless ImdbItems::ID.match?(id.to_s) && entry.catalog_imdb_id == id
    return id unless entry.kind == "episode"

    parent = entry.media_collection
    return unless parent&.available? && parent.source_key == entry.source_key && parent.kind == "series"

    evidence = entry.catalog_metadata_snapshot.source("imdb")
    return unless evidence["match_identity"] == entry.imdb_match_identity
    parent_id = parent.manually_confirmed_imdb_id || parent.official_imdb_match&.imdb_id
    return unless ImdbItems::ID.match?(parent_id.to_s) && parent.catalog_imdb_id == parent_id
    return unless evidence["input_id"] == id && evidence["parent_imdb_id"] == parent_id &&
      entry.season.is_a?(Integer) && entry.episode.is_a?(Integer) &&
      evidence["season_number"] == entry.season && evidence["episode_number"] == entry.episode

    id
  end

  def self.for(entry)
    revision = entry.is_a?(MediaItem) ? [entry.byte_size, entry.file_modified_at.to_f] : entry.updated_at.to_f
    [entry.source_key, entry.catalog_identity, entry.imdb_match_identity, screen(entry), revision].to_json
  end
end
