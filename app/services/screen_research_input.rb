require "digest"

# Only a canonical IMDb match (official or explicitly confirmed) can
# authorize a public search. The local fingerprint is never sent to it.
class ScreenResearchInput
  attr_reader :entry

  def initialize(entry)
    @entry = entry
  end

  def self.find(source_key, reference)
    match = MelotronCodexSaga::ScreenResearchProtocol::PILOT.match(reference.to_s)
    return unless match && %w[movie series].include?(match[1]) && MelotronCodexSaga::ScreenResearchProtocol.reference?(reference)
    kind, id = match.captures
    model = kind == "movie" ? MediaItem : MediaCollection
    field = kind == "movie" ? :media_item_id : :media_collection_id
    candidates = model.in_source_key(source_key).where(kind: kind)
      .where(id: ImdbTitleMatch.where(imdb_id: id).select(field))
      .or(model.in_source_key(source_key).where(kind: kind).where(id: ImdbMatchDecision.where(imdb_id: id, status: "confirmed").select(field)))
      .with_catalog_metadata_identities.order(:id)
    candidates.lazy.map { |entry| new(entry) }.find { |input| input.reference == reference }
  end

  def kind = entry.kind
  def seed_id
    return unless %w[movie series].include?(kind) && entry.available?
    id = entry.catalog_imdb_id
    id if MelotronCodexSaga::ScreenResearchSources::IMDB.match?(id.to_s) &&
      [entry.official_imdb_match&.imdb_id, entry.manually_confirmed_imdb_id].include?(id)
  end
  def reference
    "#{kind}:#{seed_id}" if seed_id
  end

  # Only the current durable provider snapshot, not manual metadata or NFO.
  def wikidata_qid
    data = entry.imported_metadata["wikidata"]
    return unless seed_id && data.is_a?(Hash) && data["imdb_id"] == seed_id && data["input_id"] == seed_id &&
      data["checked_at"].is_a?(Integer)
    data["url"].to_s[%r{\Ahttps://www\.wikidata\.org/wiki/(Q[1-9][0-9]{0,14})\z}, 1]
  end

  def signature
    source = entry.imported_metadata
    relevant = source.slice("wikidata", "cinemeta").transform_values { |data| data.slice("url", "imdb_id", "genres", "tags", "credits", "franchise") }
    Digest::SHA256.hexdigest([reference, relevant, "screen-research-v1"].to_json)
  end
end
