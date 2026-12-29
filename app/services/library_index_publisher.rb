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
      known_paths = MediaItem.where(source_key: @source_key).pluck(:relative_path).to_set
      new_paths = snapshot.entries.filter_map do |entry|
        path = entry.attributes.fetch(:relative_path)
        path unless known_paths.include?(path)
      end
      collection_ids = snapshot.collections.each_slice(BATCH_SIZE).flat_map do |batch|
        collections = batch.map { |attributes| standard_fields.merge(attributes) }
        MediaCollection.upsert_all(collections, unique_by: [:source_key, :relative_path], returning: [:relative_path, :id]).rows
      end.to_h

      snapshot.entries.each_slice(BATCH_SIZE) do |batch|
        items = batch.map do |entry|
          collection_path = entry.collection_path
          standard_fields.merge(entry.attributes, media_collection_id: collection_path && collection_ids.fetch(collection_path))
        end
        MediaItem.upsert_all(items, unique_by: [:source_key, :relative_path])
      end

      MediaItem.where(source_key: @source_key, available: true).where.not(scan_token: scan_token).update_all(available: false)
      MediaCollection.where(source_key: @source_key, available: true).where.not(scan_token: scan_token).update_all(available: false)
      LibraryIndex.upsert({ source_key: @source_key, folders: snapshot.folders, scan_token: scan_token }, unique_by: :source_key)
      CatalogSagaDiscovery.new(@source_key).incorporate(new_paths) if new_paths.any?
    end
    snapshot.entries.size
  end
end
