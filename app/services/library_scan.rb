class LibraryScan
  class Busy < StandardError; end

  def initialize(source = MediaSource.new, metadata_reader: NfoMetadataReader.new,
    publisher: LibraryIndexPublisher.new(source.key))
    @source = source
    @metadata_reader = metadata_reader
    @publisher = publisher
  end

  def call
    root = @source.root
    File.open(Rails.root.join("storage", "library-scan.lock"), "w") do |lock|
      raise Busy, I18n.t("messages.source_scan_busy") unless lock.flock(File::LOCK_EX | File::LOCK_NB)

      tree = LibraryTree.new(root)
      sidecars = LibrarySidecars.new(tree, metadata_reader: @metadata_reader)
      grouping = LibraryCollectionGrouping.new(root, sidecars: sidecars)
      interpreter = LibraryEntryInterpreter.new(tree, sidecars: sidecars, grouping: grouping)
      entries = tree.each_file.filter_map { |path, stat| interpreter.interpret(path, stat) }
      snapshot = LibrarySnapshot.new(folders: tree.folders, collections: grouping.collections, entries: entries)
      count = @publisher.publish(snapshot)
      Rails.cache.clear
      count
    end
  rescue SystemCallError => error
    Rails.logger.warn("Error al leer la biblioteca: #{error.class}")
    raise MediaSource::Unavailable, I18n.t("messages.source_scan_interrupted")
  end
end
