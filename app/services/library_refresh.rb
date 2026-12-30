class LibraryRefresh
  def initialize(source, scan: LibraryScan.new(source), probe: MediaProbe.new(source),
    posters: CommercialPosters.new(source), metadata: CatalogMetadataImport.new(source))
    @source = source
    @scan = scan
    @probe = probe
    @posters = posters
    @metadata = metadata
  end

  def call(enrich: true)
    result = { "indexed" => @scan.call }
    return result unless enrich

    # Technical metadata must be ready before importing music credits.
    probed, music = refresh_audio
    result["probed"] = probed
    result["posters"] = @posters.import
    result["metadata"] = %w[films series].to_h do |kind|
      [kind, @metadata.refresh(kind).stringify_keys]
    end.merge("music" => music)
    CatalogBackgroundRequests.notify_source(@source.key)
    CatalogDescriptionsPolicy.notify_source(@source.key)
    result
  end

  # Also used by technical-metadata jobs already queued before this refactor.
  def refresh_audio
    [@probe.refresh, @metadata.refresh("music").stringify_keys]
  end
end
