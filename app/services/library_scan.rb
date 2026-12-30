class LibraryScan
  Busy = LibraryScanLock::Busy

  def initialize(source = MediaSource.new, metadata_reader: NfoMetadataReader.new,
    publisher: LibraryIndexPublisher.new(source.key, source: source))
    @source = source
    @metadata_reader = metadata_reader
    @publisher = publisher
  end

  def call(changes: nil)
    root = @source.root
    LibraryScanLock.synchronize do
      tree = LibraryTree.new(root)
      sidecars = LibrarySidecars.new(tree, metadata_reader: @metadata_reader)
      declared_series_roots = MediaCollection.where(source_key: @source.key, kind: "series")
        .where.not(distribution: nil).pluck(:id, :relative_path).to_h
      declared_series_members = MediaItem.where(source_key: @source.key, kind: "episode", media_collection_id: declared_series_roots.keys)
        .pluck(:relative_path, :media_collection_id).to_h { |path, id| [path, declared_series_roots.fetch(id)] }
      grouping = LibraryCollectionGrouping.new(root, sidecars: sidecars, declared_series_members: declared_series_members)
      interpreter = LibraryEntryInterpreter.new(tree, sidecars: sidecars, grouping: grouping)
      entries = if changes
        # Recheck the complete selected batch before publishing. A writer
        # may have resumed copying an earlier candidate during interpretation.
        interpreted = changes.files(tree).filter_map do |path, stat|
          next unless changes.unchanged?(tree, path, stat)

          entry = interpreter.interpret(path, stat)
          [entry, path, stat] if entry
        end
        interpreted.filter_map { |entry, path, stat| entry if changes.unchanged?(tree, path, stat) }
      else
        tree.each_file.filter_map { |path, stat| interpreter.interpret(path, stat) }
      end
      return 0 if changes && entries.empty?

      collections = grouping.collections
      if changes
        referenced = entries.map(&:collection_path).to_set
        collections = collections.select { |collection| referenced.include?(collection.fetch(:relative_path)) }
      end
      snapshot = LibrarySnapshot.new(folders: tree.folders, collections: collections, entries: entries)
      count = changes ? @publisher.publish(snapshot, incremental: true) : @publisher.publish(snapshot)
      Rails.cache.clear
      LocalMusicRelationRequests.notify_source(@source.key) if !changes || entries.any? { |entry| entry.attributes[:kind]=="track" }
      count
    end
  rescue SystemCallError => error
    Rails.logger.warn("Error al leer la biblioteca: #{error.class}")
    raise MediaSource::Unavailable, I18n.t("messages.source_scan_interrupted")
  end
end
