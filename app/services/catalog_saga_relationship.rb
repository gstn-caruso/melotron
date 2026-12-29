# Membership is evidence, not a similarity score. Only a local explicit Kodi
# movie set or a Wikidata franchise linked to the current IMDb identity counts.
class CatalogSagaRelationship
  Relation = Data.define(:key, :title, :provider, :id)
  WIKIDATA_ID = /\AQ[1-9]\d{0,14}\z/

  def self.for(entry)
    return unless entry.available? && %w[movie series].include?(entry.kind)

    # An explicit local set is a curated choice; a provider cannot replace it.
    set = entry.nfo_metadata["movie_set"]
    if entry.kind == "movie" && valid_title?(set)
      return Relation.new(key: "nfo:#{Digest::SHA256.hexdigest(set)}", title: set, provider: "nfo", id: set)
    end

    imdb = entry.catalog_imdb_id
    data = current_provider_evidence(entry, imdb)
    franchise = data&.fetch("franchise", nil)
    if franchise.is_a?(Hash) && WIKIDATA_ID.match?(franchise["id"].to_s) &&
        imdb.present? && data["imdb_id"] == imdb && valid_title?(franchise["title"])
      Relation.new(key: "wikidata:#{franchise.fetch('id')}", title: franchise.fetch("title"),
        provider: "wikidata", id: franchise.fetch("id"))
    end
  end

  def self.current_provider_evidence(entry, imdb)
    return if imdb.blank?

    sources = entry.imported_metadata
    %w[wikidata_franchise wikidata].filter_map { |provider| sources[provider] }
      .select { |data| data["imdb_id"] == imdb && data["checked_at"].is_a?(Numeric) && data["franchise"].is_a?(Hash) }
      .max_by { |data| data["checked_at"] }
  end

  # A successful lookup with no positive assertion is not proof that an
  # established franchise has ended. Retain positive evidence separately
  # from general metadata; a new canonical IMDb ID still invalidates it.
  def self.retain_provider_evidence(entry, data)
    id = entry.catalog_imdb_id
    evidence = [data, current_provider_evidence(entry, id)].compact.find do |candidate|
      candidate["imdb_id"] == id && candidate["franchise"].is_a?(Hash)
    end
    return unless evidence && id.present?
    return if entry.catalog_metadata_snapshot.content("wikidata_franchise") == { "imdb_id" => id, "franchise" => evidence["franchise"], "input_id" => id }

    entry.record_catalog_metadata("wikidata_franchise", { "imdb_id" => id, "franchise" => evidence["franchise"] }, input_id: id)
  end

  def self.valid_title?(title)
    title.is_a?(String) && title.present? && title.length <= 180 && !title.match?(/[<>\p{Cc}]/)
  end

  def self.scope(model, source, relation)
    available = model.in_source_key(source).where(kind: model == MediaItem ? "movie" : "series")
    if relation.provider == "wikidata"
      available.where("json_extract(catalog_metadata, '$.sources.wikidata.franchise.id') = ? OR json_extract(catalog_metadata, '$.sources.wikidata_franchise.franchise.id') = ?", relation.id, relation.id)
    elsif model == MediaItem
      available.where("json_extract(nfo_metadata, '$.movie_set') = ?", relation.id)
    else
      available.none
    end
  end
end
