require "securerandom"

class LibraryIndexPublisher
  BATCH_SIZE = 300

  def initialize(source_key, source: nil)
    @source_key = source_key
    @source = source
  end

  def publish(snapshot, incremental: false)
    scan_token = SecureRandom.hex
    standard_fields = { source_key: @source_key, scan_token: scan_token, available: true }

    design_works = []
    MediaItem.transaction(requires_new: true) do
      design_enabled = CatalogSectionDesignPolicy.enabled_surfaces.any?
      known_collection_ids = MediaCollection.where(source_key: @source_key).ids.to_set if design_enabled
      known_revisions = MediaItem.where(source_key: @source_key).pluck(:id, :byte_size, :file_modified_at)
        .to_h { |id, size, modified| [id, MediaFileRevision.new(size, modified)] }
      changed_video_ids = []
      synopsis_ids = []
      synopsis_collection_ids = []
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
      if BriefSynopsis.enabled?
        synopsis_collection_ids = snapshot.collections.filter_map do |collection|
          collection_ids.fetch(collection.fetch(:relative_path)) if collection.fetch(:kind).in?(%w[series album]) && collection[:description].present?
        end
      end
      if design_enabled
        snapshot.collections.each do |collection|
          next if known_collection_ids.include?(collection_ids.fetch(collection.fetch(:relative_path)))
          design_works << collection.values_at(:kind, :category) if collection.fetch(:kind).in?(%w[series album])
        end
      end

      snapshot.entries.each_slice(BATCH_SIZE) do |batch|
        items = batch.map do |entry|
          collection_path = entry.collection_path
          standard_fields.merge(entry.attributes, media_collection_id: collection_path && collection_ids.fetch(collection_path))
        end
        persisted = MediaItem.upsert_all(items, unique_by: [:source_key, :relative_path], returning: [:id, :relative_path])
        sets = items.to_h { |item| [item.fetch(:relative_path), item.fetch(:nfo_metadata, {})["movie_set"]] }
        indexed_entries = items.index_by { |item| item.fetch(:relative_path) }
        persisted.rows.each do |id, path|
          changed_set_ids << id if sets[path] != known_sets[id]
          attributes = indexed_entries.fetch(path)
          if BriefSynopsis.enabled? && MediaItem::VIDEO_KINDS.include?(attributes.fetch(:kind)) &&
              (attributes[:description].present? || attributes[:localized_descriptions].present?)
            synopsis_ids << id
          end
          if MediaItem::VIDEO_KINDS.include?(attributes.fetch(:kind)) &&
              known_revisions[id] != MediaFileRevision.new(attributes.fetch(:byte_size), attributes.fetch(:file_modified_at).floor(6))
            changed_video_ids << id
          end
          next if known_revisions.key?(id)

          new_paths << path
          if design_enabled && attributes.fetch(:kind).in?(%w[movie video])
            design_works << attributes.values_at(:kind, :category)
          end
        end
      end

      MovieSlug.assign_missing!(MediaItem.where(source_key: @source_key))
      SeriesSlug.assign_missing!(MediaCollection.where(source_key: @source_key))

      if incremental
        folders = LibraryIndex.folders_for_key(@source_key) | snapshot.folders
      else
        MediaItem.where(source_key: @source_key, available: true).where.not(scan_token: scan_token).update_all(available: false)
        MediaCollection.where(source_key: @source_key, available: true).where.not(scan_token: scan_token).update_all(available: false)
        folders = snapshot.folders
      end
      LibraryIndex.upsert({ source_key: @source_key, folders: folders, scan_token: scan_token }, unique_by: :source_key)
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
      VideoPreviewRequests.notify(@source_key, changed_video_ids, source: @source)
      if synopsis_ids.any? || synopsis_collection_ids.any?
        ActiveRecord.after_all_transactions_commit do
          PrepareBriefSynopsisJob.notify_scope(MediaItem.in_source_key(@source_key).where(id: synopsis_ids), @source_key)
          PrepareBriefSynopsisJob.notify_scope(MediaCollection.in_source_key(@source_key).where(id: synopsis_collection_ids), @source_key)
        end
      end
      surfaces = CatalogSectionDesignPolicy.affected_surfaces(design_works)
      if surfaces.any?
        ActiveRecord.after_all_transactions_commit do
          begin
            RequestCatalogSectionDesignsJob.set(wait: 1.minute).perform_later(@source_key, surfaces)
          rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError, ActiveRecord::ActiveRecordError => error
            # The daily design check can recover. Index publication is already committed.
            Rails.logger.warn("Diseño de sección: fallo de aviso #{error.class}")
          end
        end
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
