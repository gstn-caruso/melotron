class CatalogResearchInventory
  def initialize(source)
    @source = source
  end

  def seeds
    result = {}
    screens(MediaCollection, "series", :media_collection_id).find_each { |entry| remember(result, CatalogResearchSeed.for(entry)) }
    screens(MediaItem, %w[movie video episode], :media_item_id).find_each { |entry| remember(result, CatalogResearchSeed.for(entry)) }
    albums.find_each { |entry| remember(result, CatalogResearchSeed.for(entry)) }
    [artist_entries(MediaCollection, "album"), artist_entries(MediaItem, "track")].each do |scope|
      scope.find_each { |entry| remember(result, CatalogResearchSeed.artist(entry)) }
    end
    sagas.find_each { |saga| remember(result, CatalogResearchSeed.for(saga)) }
    result.values.compact
  end

  # Recheck a selected seed against just its candidate rows, not the whole
  # catalogue. No network or file access in the revalidation.
  def current?(seed)
    result = {}
    case seed.kind
    when "movie", "episode", "video", "series"
      model, field = seed.kind == "series" ? [MediaCollection, :media_collection_id] : [MediaItem, :media_item_id]
      scope = screens(model, seed.kind, field, id: seed.id)
      scope.find_each { |entry| remember(result, CatalogResearchSeed.for(entry)) }
    when "album"
      albums.where("json_extract(catalog_metadata, '$.sources.musicbrainz.release_group_id') = ?", seed.id)
        .find_each { |entry| remember(result, CatalogResearchSeed.for(entry)) }
    when "artist"
      [artist_entries(MediaCollection, "album"), artist_entries(MediaItem, "track")].each do |scope|
        scope.where("json_extract(catalog_metadata, '$.sources.musicbrainz.credits.artist[0].musicbrainz_id') = ?", seed.id)
          .find_each { |entry| remember(result, CatalogResearchSeed.artist(entry)) }
      end
    when "saga"
      sagas.find_each { |saga| remember(result, CatalogResearchSeed.for(saga)) }
    end
    result[[seed.kind, seed.id]] == seed
  end

  private

  def screens(model, kind, field, id: nil)
    matches = ImdbTitleMatch.all
    decisions = ImdbMatchDecision.where(status: "confirmed")
    if id
      matches = matches.where(imdb_id: id)
      decisions = decisions.where(imdb_id: id)
    end
    scope = model.in_source(@source).where(kind: kind)
    public_only = if id
      scope.where("json_extract(catalog_metadata, '$.sources.public_identity.imdb_id') = ?", id)
    else
      scope.where("json_extract(catalog_metadata, '$.sources.public_identity.imdb_id') IS NOT NULL")
    end
    scope.where(id: matches.select(field)).or(scope.where(id: decisions.select(field))).or(public_only).with_catalog_metadata_identities
  end

  def albums
    MediaCollection.in_source(@source).where(kind: "album")
      .where("json_extract(catalog_metadata, '$.sources.musicbrainz.release_group_id') IS NOT NULL")
  end

  def artist_entries(model, kind)
    model.in_source(@source).where(kind: kind)
      .where("json_extract(catalog_metadata, '$.sources.musicbrainz.credits.artist[0].musicbrainz_id') IS NOT NULL")
  end

  def sagas
    CatalogSaga.in_source_key(@source.key).includes(members: [:media_item, :media_collection])
  end

  def remember(result, seed)
    return unless seed
    key = [seed.kind, seed.id]
    # Alias copies with contradictory source fingerprints do not establish
    # authority for sending either to the model.
    return result[key] = seed unless result.key?(key)
    return if result[key] == seed
    result[key] = nil
  end
end
