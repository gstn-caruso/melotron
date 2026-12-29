require "securerandom"

class LibraryIndexPublisher
  BATCH_SIZE = 300

  def initialize(source_key)
    @source_key = source_key
  end

  def publish(snapshot)
    scan_token = SecureRandom.hex
    standard_fields = { source_key: @source_key, scan_token: scan_token, available: true }

    MediaItem.transaction(requires_new: true) do
      known_ids = MediaItem.where(source_key: @source_key).ids.to_set
      # Detect additions and changes to explicit NFO sets without revisiting
      # every unrelated entry or making any external request.
      known_sets = MediaItem.where(source_key: @source_key, kind: "movie")
        .where("json_extract(nfo_metadata, '$.movie_set') IS NOT NULL")
        .pluck(:id, Arel.sql("json_extract(nfo_metadata, '$.movie_set')")).to_h
      changed_set_ids = []
      relationship_members = CatalogSagaMember.joins(:catalog_saga)
        .where(catalog_sagas: { source_key: @source_key }, decision: "auto")
        .where("evidence LIKE 'wikidata:%' OR evidence LIKE 'nfo:%'")
      # Snapshot just derived members' prior identities; an updated or moved
      # file can otherwise retain a relation from a mismatched provider.
      known_movie_identities = relationship_identities(MediaItem, relationship_members.pluck(:media_item_id).compact)
      known_series_identities = relationship_identities(MediaCollection, relationship_members.pluck(:media_collection_id).compact)
      new_paths = []
      collection_ids = snapshot.collections.each_slice(BATCH_SIZE).flat_map do |batch|
        collections = batch.map { |attributes| standard_fields.merge(attributes) }
        MediaCollection.upsert_all(collections, unique_by: [:source_key, :relative_path], returning: [:relative_path, :id]).rows
      end.to_h

      snapshot.entries.each_slice(BATCH_SIZE) do |batch|
        items = batch.map do |entry|
          collection_path = entry.collection_path
          standard_fields.merge(entry.attributes, media_collection_id: collection_path && collection_ids.fetch(collection_path))
        end
        persisted = MediaItem.upsert_all(items, unique_by: [:source_key, :relative_path], returning: [:id, :relative_path])
        sets = items.to_h { |item| [item.fetch(:relative_path), item.fetch(:nfo_metadata, {})["movie_set"]] }
        persisted.rows.each do |id, path|
          changed_set_ids << id if sets[path] != known_sets[id]
          new_paths << path unless known_ids.include?(id)
        end
      end

      MediaItem.where(source_key: @source_key, available: true).where.not(scan_token: scan_token).update_all(available: false)
      MediaCollection.where(source_key: @source_key, available: true).where.not(scan_token: scan_token).update_all(available: false)
      LibraryIndex.upsert({ source_key: @source_key, folders: snapshot.folders, scan_token: scan_token }, unique_by: :source_key)
      CatalogSagaDiscovery.new(@source_key).incorporate(new_paths) if new_paths.any?
      changed_set_ids |= changed_identity_ids(MediaItem, known_movie_identities)
      changed_set_ids.uniq.each_slice(BATCH_SIZE) do |ids|
        entries = MediaItem.in_source_key(@source_key).where(id: ids, kind: "movie").with_catalog_metadata_identities
        CatalogSagaRelationshipDiscovery.new(@source_key).incorporate(entries)
      end
      changed_identity_ids(MediaCollection, known_series_identities).each_slice(BATCH_SIZE) do |ids|
        entries = MediaCollection.in_source_key(@source_key).where(id: ids, kind: "series").with_catalog_metadata_identities
        CatalogSagaRelationshipDiscovery.new(@source_key).incorporate(entries)
      end
    end
    snapshot.entries.size
  end

  private

  def relationship_identities(model, ids)
    model.where(id: ids).pluck(:id, :kind, :title, :original_title, :artist, :year, :imdb_id).to_h { |id, *identity| [id, identity] }
  end

  def changed_identity_ids(model, known)
    relationship_identities(model, known.keys).filter_map { |id, identity| id if known[id] != identity }
  end
end
