require "digest"
require Rails.root.join("lib/melotron_codex_saga/screen_research_protocol")

# A research seed is a public identity, not a filename or a personal history.
class CatalogResearchSeed
  Seed = Data.define(:kind, :id, :signature, :wikidata_qid) do
    def reference = kind == "artist" ? id : "#{kind}:#{id}"
  end
  PRIORITY = %w[movie series saga album artist video episode director].freeze

  def self.for(entry)
    return saga(entry) if entry.is_a?(CatalogSaga)
    return unless entry.available?
    case entry.kind
    when "movie", "series", "video", "episode"
      id = CatalogPublicIdentity.imdb_reference(entry)
      return unless id
      material = entry.imported_metadata.slice("wikidata", "cinemeta").transform_values do |data|
        data.slice("url", "imdb_id", "genres", "tags", "credits", "franchise")
      end
      proof = CatalogPublicIdentity.current(entry)
      material["public_identity"] = proof.slice("provider", "qid", "imdb_id", "evidence") if proof && proof["imdb_id"] == id
      build(entry.kind, id, material, verified_qid(entry, id))
    when "album"
      data = entry.imported_metadata["musicbrainz"]
      return unless data.is_a?(Hash) && data["checked_at"].is_a?(Integer)
      id = data["release_group_id"]
      return unless ScreenResearchSources::MBID.match?(id.to_s) &&
        data["url"].to_s.match?(%r{\Ahttps://musicbrainz\.org/(?:release|release-group)/[0-9a-f-]{36}\z})
      build("album", id, data.except("checked_at"), nil)
    end
  end

  def self.artist(entry)
    identity = MusicRecommendationSeeds.artist_for(entry)
    build("artist", identity.first, identity.first, nil) if identity
  end

  def self.saga(saga)
    members = saga.independent_works
    return unless members.size >= 2
    references = members.map do |entry|
      id = CatalogEnrichmentIdentity.screen(entry)
      evidence = CatalogSagaRelationship.current_provider_evidence(entry, id)
      return unless id && evidence && evidence.dig("franchise", "id").to_s.match?(ScreenResearchSources::QID)
      [id, evidence.fetch("franchise").fetch("id")]
    end
    ids = references.map(&:last).uniq
    return unless ids.one? && references.map(&:first).uniq.size >= 2
    build("saga", ids.first, references.uniq.sort, ids.first)
  end

  def self.verified_qid(entry, id)
    proof = CatalogPublicIdentity.current(entry)
    return proof["qid"] if proof && proof["provider"] == "wikidata" && proof["imdb_id"] == id
    data = entry.imported_metadata["wikidata"]
    return unless data.is_a?(Hash) && data["imdb_id"] == id && data["input_id"] == id &&
      data["checked_at"].is_a?(Integer)
    data["url"].to_s[%r{\Ahttps://www\.wikidata\.org/wiki/(Q[1-9][0-9]{0,14})\z}, 1]
  end

  def self.build(kind, id, material, qid)
    Seed.new(kind, id, Digest::SHA256.hexdigest([kind, id, material, "entity-research-v1"].to_json), qid)
  end
  private_class_method :build, :verified_qid

  ScreenResearchSources = MelotronCodexSaga::ScreenResearchSources
end
