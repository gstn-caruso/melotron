# This is not the local RelatedMedia collection. Candidates are public
# metadata, never MediaItems and never playback targets.
class ExternalWorkDiscoveries
  def initialize(entry, visible_items: nil)
    @entry = entry
    @visible_items = visible_items || MediaItem.where(source_key: entry.source_key, available: true)
  end

  def cards
    candidates.reject { |candidate| local?(candidate) }
  end

  def local_cards
    candidates.filter_map do |candidate|
      target = local_target(candidate)
      candidate.merge("local_entry" => target) if target
    end
  end

  private

  def candidates
    @candidates ||= begin
      seed = CatalogResearchSeed.for(@entry)
      if seed
        research = PublicWorkResearch.find_by(seed_kind: seed.kind, seed_id: seed.id)
        publication = research&.publication
        if publication && (!seed.wikidata_qid || seed.wikidata_qid == publication["seed_qid"])
          publication.fetch("recommendations").first(MelotronCodexSaga::ScreenResearchProtocol::MAX_RECOMMENDATIONS)
        else
          []
        end
      else
        []
      end
    end
  end

  def local_target(candidate)
    prefix, id = candidate.fetch("canonical_id").split(":", 2)
    collections = MediaCollection.where(source_key: @entry.source_key, available: true)
    case prefix
    when "imdb"
      scope, field = candidate["kind"] == "series" ? [collections.where(kind: "series"), :media_collection_id] :
        [@visible_items.where(kind: %w[movie video episode]), :media_item_id]
      scope.where(id: ImdbTitleMatch.where(imdb_id: id).select(field))
        .or(scope.where(id: ImdbMatchDecision.where(imdb_id: id, status: "confirmed").select(field)))
        .or(scope.where("json_extract(catalog_metadata, '$.sources.public_identity.imdb_id') = ?", id))
        .with_catalog_metadata_identities.order(:id).find { |entry| CatalogPublicIdentity.imdb_reference(entry) == id }
    when "musicbrainz_release_group"
      LocalMusicIdentity.album_entries(@entry.source_key,id).find(&:available?)
    when "musicbrainz_artist"
      LocalMusicIdentity.artist_entries(@entry.source_key,id).find(&:available?)
      # Artist routes use the exact credited entry, never a title guess.
    end
  end

  def local?(candidate)
    kind = candidate.fetch("kind")
    prefix, id = candidate.fetch("canonical_id").split(":", 2)
    # Include unavailable/hidden records, since they remain in the library.
    items = MediaItem.where(source_key: @entry.source_key)
    collections = MediaCollection.where(source_key: @entry.source_key)
    case prefix
    when "imdb"
      return true if owned_imdb?(items.where(kind: %w[movie video episode]), id, :media_item_id) ||
        owned_imdb?(collections.where(kind: "series"), id, :media_collection_id)
      scope = kind == "series" ? collections.where(kind: "series") : items.where(kind: %w[movie video episode])
      owned_title?(scope, candidate)
    when "musicbrainz_artist"
      LocalMusicIdentity.artist_entries(@entry.source_key,id).any?
    when "musicbrainz_release_group"
      LocalMusicIdentity.album_entries(@entry.source_key,id).any?
    when "youtube"
      owned_title?(items.where(kind: %w[movie video]), candidate)
    else
      true
    end
  end

  def owned_imdb?(scope, id, field)
    # Conservatively exclude recorded positive identities even if the file is
    # hidden or unavailable. An explicit rejection must not claim ownership.
    scope.where(imdb_id: id).or(scope.where("relative_path LIKE ?", "%#{id}%"))
      .or(scope.where(id: ImdbTitleMatch.where(imdb_id: id).select(field)))
      .or(scope.where(id: ImdbMatchDecision.where(imdb_id: id, status: "confirmed").select(field)))
      .or(scope.where("json_extract(catalog_metadata, '$.sources.public_identity.imdb_id') = ?", id))
      .with_catalog_metadata_identities.any? { |entry| CatalogPublicIdentity.imdb_reference(entry) == id || entry.catalog_imdb_id == id }
  end

  def owned_title?(scope, candidate)
    title = MediaText.normalize(candidate.fetch("title"))
    return false if title.blank?
    scope.where("search_text LIKE ? OR manual_search_text LIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(title)}%", "%#{ActiveRecord::Base.sanitize_sql_like(title)}%")
      .any? do |entry|
        names = [entry.display_title, entry.title, entry.original_title].compact.map { |name| MediaText.normalize(name) }
        names.include?(title) && (candidate["year"].nil? || entry.display_year.nil? || candidate["year"] == entry.display_year)
      end
  end
end
