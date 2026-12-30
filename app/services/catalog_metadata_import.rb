class CatalogMetadataImport
  KINDS = %w[films series music].freeze
  CURSOR_KINDS = { "films" => %w[movie], "series" => %w[series], "music" => %w[album track] }.freeze

  def initialize(source = MediaSource.new, movies: MovieCatalogMetadata.new, music: MusicBrainzCatalogMetadata.new)
    @source = source
    @movies = movies
    @music = music
  end

  def refresh(kind, force: false, limit: nil, after: nil)
    raise ArgumentError, "Usá films, series o music." unless KINDS.include?(kind)
    raise ArgumentError, "El límite debe ser un entero positivo." if limit && (!limit.is_a?(Integer) || !limit.positive?)
    raise ArgumentError, "No combines force con un límite: los lotes normales avanzan sobre pendientes." if limit && force
    raise ArgumentError, "La continuación requiere un límite." if after && !limit
    @cursor_kinds = CURSOR_KINDS.fetch(kind)
    @after = parse_cursor(after) if after
    @after = nil unless after
    @next_cursor = nil
    return { updated: 0, errors: [] } unless @source.configured?

    path = Rails.root.join("storage", "catalog-metadata-#{@source.key}-#{kind}.lock")
    outcome = CatalogProviderLookupLock.synchronize do
      File.open(path, "a") do |lock|
        lock.flock(File::LOCK_EX)
        @errors = []
        @force = force
        @remaining = limit
        updated = case kind
        when "films" then refresh_films
        when "series" then refresh_series
        when "music" then refresh_music
        end
        { updated: updated, errors: @errors.uniq }.tap { |result| result[:next_cursor] = @next_cursor if limit }
      end
    end
    ScreenResearchRequests.notify_source(@source.key, kind: kind == "films" ? "movie" : "series") if kind.in?(%w[films series])
    outcome
  rescue CatalogProviderLookupLock::Busy => error
    { updated: 0, errors: [error.message] }
  end

  private

  def refresh_music
    tracks = MediaItem.in_source(@source).where(kind: "track")
    albums = Album.in_source(@source)
    entries = albums.order(:id).to_a + tracks.where(media_collection_id: nil).order(:id).to_a
    embedded = EmbeddedAudioMetadata.new(tracks)
    tags = entries.to_h { |entry| [entry, embedded.for(entry)] }
    candidates = entries.reject do |entry|
      data = tags.fetch(entry)
      data == entry.catalog_metadata_snapshot.content("embedded") &&
        fresh?(entry, "musicbrainz") && entry.catalog_metadata_snapshot.input_id("musicbrainz") == data["musicbrainz_id"]
    end
    tags = tags.slice(*take_pending(candidates))

    updated = Set.new
    tags.each do |entry, data|
      saved = entry.catalog_metadata_snapshot.content("embedded")
      updated << entry if data != saved && entry.record_catalog_metadata("embedded", data)
    end

    pending = tags.keys.reject do |entry|
      data = tags.fetch(entry)
      fresh?(entry, "musicbrainz") && entry.catalog_metadata_snapshot.input_id("musicbrainz") == data["musicbrainz_id"]
    end
    pending.each_slice(12) do |batch|
      groups = fetch { @music.album_groups(batch.select { |entry| entry.kind == "album" }, tags) }
      batch.each do |entry|
        data = tags.fetch(entry)
        next if entry.kind == "album" && groups.nil? && data["musicbrainz_id"].nil?

        details = fetch { @music.details(entry, data, group: groups&.[](entry)) }
        next unless details

        stored = entry.record_catalog_metadata("musicbrainz", details.compact, input_id: data["musicbrainz_id"])
        updated << entry if stored && details.present?
      end
    end
    updated.size
  end

  def refresh_films
    scope = MediaItem.in_source(@source).where(kind: "movie").includes(:imdb_title_match, :imdb_match_decisions)
    scope.find_in_batches(batch_size: 20).sum do |batch|
      # Public-only proof is owned by incremental enrichment. The legacy
      # title-search path cannot replace a source bound to that stronger proof.
      batch = take_pending(batch.reject { |film| CatalogPublicIdentity.public_only?(film) || (fresh?(film, "wikidata") && fresh?(film, "cinemeta")) })
      next 0 if batch.empty?

      updated = Set.new
      lookup = batch.reject { |film| fresh?(film, "wikidata") }
      batch.reject { |film| fresh?(film, "cinemeta") }.each do |film|
        previous_id = film.imported_metadata.dig("cinemeta", "imdb_id")
        cinemeta = fetch { @movies.cinemeta(film) }
        next unless cinemeta

        updated << film if record_screen_metadata(film, "cinemeta", cinemeta)
        lookup |= [film] if cinemeta["imdb_id"].present? && cinemeta["imdb_id"] != previous_id
      end
      matches = fetch { @movies.wikidata(lookup) }
      if matches
        lookup.each do |film|
          updated << film if record_screen_metadata(film, "wikidata", matches.fetch(film.id, {}))
        end
        CatalogSagaRelationshipDiscovery.new(@source.key).incorporate(lookup.filter_map(&:reload_current_catalog_entry))
      end
      updated.size
    end
  end

  def refresh_series
    scope = Series.in_source(@source).with_catalog_metadata_identities
    scope.find_in_batches(batch_size: 20).sum do |batch|
      ids = batch.filter_map do |show|
        next if CatalogPublicIdentity.public_only?(show)

        id = ImdbItems.id_from(show.catalog_imdb_id)
        [show, id] if id
      end.to_h
      pending = ids.keys.reject { |show| %w[cinemeta wikidata].all? { |provider| series_provider_fresh?(show, provider, ids.fetch(show)) } }
      selected = take_pending(pending)
      next 0 if selected.empty?

      updated = Set.new
      selected.reject { |show| series_provider_fresh?(show, "cinemeta", ids.fetch(show)) }.each do |show|
        id = ids.fetch(show)
        details = fetch { @movies.cinemeta_series(id) }
        next unless details

        updated << show if record_screen_metadata(show, "cinemeta", details, input_id: id)
      end
      lookup = selected.reject { |show| series_provider_fresh?(show, "wikidata", ids.fetch(show)) }
      if lookup.any? && (matches = fetch { @movies.wikidata(lookup) })
        lookup.each do |show|
          updated << show if record_screen_metadata(show, "wikidata", matches.fetch(show.id, {}), input_id: ids.fetch(show))
        end
        CatalogSagaRelationshipDiscovery.new(@source.key).incorporate(lookup.filter_map(&:reload_current_catalog_entry))
      end
      updated.size
    end
  end

  # The adapter reports the input when it chose the lookup path. Keep that
  # provenance separate from content so an empty attempt isn't a new result.
  def record_screen_metadata(entry, provider, result, input_id: nil)
    input_id = result.fetch("input_id", input_id)
    data = result.except("input_id")
    if provider == "wikidata" && entry.accepts_catalog_provider_identity?(provider_id: data["imdb_id"], input_id: input_id)
      CatalogSagaRelationship.retain_provider_evidence(entry, data)
    end
    stored = entry.record_catalog_metadata(provider, data, input_id: input_id) && data.present?
    PrepareBriefSynopsisJob.notify(entry) if stored
    stored
  end

  def series_provider_fresh?(show, provider, id)
    fresh?(show, provider) && show.catalog_metadata_snapshot.input_id(provider) == id
  end

  def take_pending(entries)
    return entries unless @remaining

    candidates = @after ? entries.select { |entry| (cursor_key(entry.kind, entry.id) <=> @after).positive? } : entries
    selected = candidates.first(@remaining)
    @remaining -= selected.size
    @next_cursor = "#{selected.last.kind}:#{selected.last.id}" if selected.any?
    selected
  end

  def parse_cursor(after)
    match = /\A([a-z]+):([1-9]\d*)\z/.match(after)
    unless match && @cursor_kinds.include?(match[1])
      raise ArgumentError, "Continuación inválida para este tipo de catálogo."
    end

    cursor_key(match[1], match[2].to_i)
  end

  def cursor_key(kind, id)
    [@cursor_kinds.index(kind), id]
  end

  def fresh?(entry, source)
    !@force && entry.catalog_provider_identity_matches?(source) && entry.catalog_metadata_snapshot.fresh?(source, at: Time.current)
  end

  def fetch
    yield
  rescue CatalogMetadataClient::Unavailable => error
    @errors << error.message
    Rails.logger.warn("Metadatos del catálogo: #{error.message}")
    nil
  end
end
