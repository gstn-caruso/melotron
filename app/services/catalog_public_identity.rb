# Publicly corroborated identity, separate from an official IMDb dataset match
# and from manual decisions. It never grants an IMDb rating or changes an ID.
class CatalogPublicIdentity
  QID = /\AQ[1-9]\d*\z/

  PARENT_UNSPECIFIED = Object.new.freeze

  def self.fingerprint(entry)
    revision = [entry.byte_size, entry.file_modified_at.to_f] if entry.is_a?(MediaItem)
    Digest::SHA256.hexdigest([entry.source_key, entry.kind, entry.catalog_identity, entry.imdb_match_identity, revision].to_json)
  end

  def self.current(entry, parent: PARENT_UNSPECIFIED, parent_imdb: PARENT_UNSPECIFIED)
    data = entry.catalog_metadata_snapshot.source("public_identity")
    return if data.empty?
    return unless data["fingerprint"] == fingerprint(entry) && data["kind"] == entry.kind
    id = data["imdb_id"]
    return if id && (!ImdbItems::ID.match?(id) || entry.imdb_candidate_rejected?(id))
    expected = entry.catalog_imdb_id || entry.local_imdb_id
    return if expected && id != expected
    return if entry.current_imdb_decisions.any? && !entry.manually_confirmed_imdb_id
    if entry.kind == "episode"
      reference = parent.equal?(PARENT_UNSPECIFIED) ? parent_reference(entry) : parent
      return unless data["parent"] == reference && data["parent"].present? &&
        [data["season"], data["episode"]] == [entry.season, entry.episode]
    end
    if data["evidence"] == "exact_title_type_two_episodes"
      anchors = data["episode_evidence"]
      return unless entry.kind == "series" && anchors.is_a?(Array) && anchors.size == 2 && anchors.all? { |row| row.is_a?(Hash) && row["id"].is_a?(Integer) }
      current = entry.available_items.where(kind: "episode", id: anchors.pluck("id")).pluck(:id, :season, :episode, :title).to_h do |id, season, number, title|
        [id, { "id" => id, "season" => season, "episode" => number, "title" => MediaText.normalize(title) }]
      end
      return unless anchors.all? { |anchor| current[anchor["id"]] == anchor }
    end
    case data["provider"]
    when "wikidata" then data if QID.match?(data["qid"].to_s) && data["entity_url"] == "https://www.wikidata.org/wiki/#{data['qid']}"
    when "cinemeta" then data if ImdbItems::ID.match?(id.to_s) && data["entity_url"] == "#{MovieCatalogMetadata::CINEMETA}/meta/#{entry.kind}/#{id}.json"
    when "cinemeta_episode"
      url_id = data["entity_url"].to_s[%r{\Ahttps://v3-cinemeta\.strem\.io/meta/series/(tt\d+)\.json\z}, 1]
      expected_parent_imdb = parent_imdb.equal?(PARENT_UNSPECIFIED) ? imdb_reference(entry.media_collection) : parent_imdb
      data if data["parent"].present? && data["episode_ref"].present? && url_id && url_id == expected_parent_imdb && (data["episode_ref"] == "#{url_id}:#{entry.season}:#{entry.episode}" || data["episode_ref"] == id)
    end
  end

  def self.public_only?(entry)
    !CatalogEnrichmentIdentity.screen(entry) && current(entry).present?
  end

  def self.reference(entry)
    CatalogEnrichmentIdentity.screen(entry) || current(entry)&.then { |data| data["qid"] || data["imdb_id"] }
  end

  def self.imdb_reference(entry)
    CatalogEnrichmentIdentity.screen(entry) || current(entry)&.fetch("imdb_id", nil)
  end

  def self.film_source_identity(entry)
    id = reference(entry)
    id && !CatalogEnrichmentIdentity.screen(entry) ? [entry.wikidata_film_identity, id].to_json : entry.wikidata_film_identity
  end

  def self.parent_reference(entry)
    parent = entry.media_collection
    reference(parent) if parent&.available? && parent.source_key == entry.source_key && parent.kind == "series"
  end
end
