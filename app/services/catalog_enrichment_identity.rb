require "digest"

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
    revision = if entry.is_a?(MediaItem)
      embedded = entry.file_metadata if entry.kind == "track"
      tags = embedded.data.dig("format", "tags") if embedded&.current_for?(entry)
      [entry.byte_size, entry.file_modified_at.to_f, (Digest::SHA256.hexdigest(tags.to_json) if tags)]
    else
      collection_revision(entry)
    end
    [entry.source_key, entry.catalog_identity, entry.imdb_match_identity, screen(entry), revision].to_json
  end

  def self.collection_revision(entry)
    members = entry.available_items.reorder(:id)
    material = members.pluck(:id, :kind, :title, :disc, :track, :season, :episode, :byte_size, :file_modified_at)
    # Newly indexed embedded identifiers can improve an album match, but a
    # scan_token/updated_at bump on an unchanged library is not new evidence.
    tags = if entry.kind == "album"
      MediaFileMetadata.current_revision.merge(members).reorder("media_items.id").pluck("media_items.id",
        Arel.sql("json_extract(media_file_metadata.data, '$.format.tags')"))
    end
    Digest::SHA256.hexdigest([entry.nfo_metadata, material, tags].to_json)
  end
  private_class_method :collection_revision
end
