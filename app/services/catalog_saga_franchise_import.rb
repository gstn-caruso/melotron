# A separate, explicitly invoked enrichment for the initial catalogue. It has
# no side effects on the normal Wikidata snapshot's freshness or credits.
class CatalogSagaFranchiseImport
  MAX_BATCH = 20
  INTERVAL = 60.seconds

  def initialize(source, provider: MovieCatalogMetadata.new, clock: -> { Time.current },
    lock_path: Rails.root.join("storage", "saga-franchise-enrichment.lock"))
    @source = source
    @provider = provider
    @clock = clock
    @lock_path = lock_path
  end

  def call(limit:, after: nil)
    raise ArgumentError, "Límite entre 1 y #{MAX_BATCH}." unless (1..MAX_BATCH).cover?(limit)
    raise ArgumentError, "Biblioteca no configurada." unless @source.configured?

    discovery = CatalogSagaRelationshipDiscovery.new(@source.key)
    entries, continuation = discovery.page(limit, after)
    entries = entries.filter_map do |entry|
      id = entry.catalog_imdb_id
      [entry, id] if ImdbItems::ID.match?(id.to_s) && pending?(entry, id)
    end
    outcome = { queried: 0, confirmed: 0, next_cursor: continuation }
    return outcome if entries.empty?

    CatalogProviderLookupLock.synchronize do
      with_franchise_lock(entries, discovery, outcome)
    end
  rescue CatalogProviderLookupLock::Busy => error
    raise ArgumentError, error.message
  end

  private def with_franchise_lock(entries, discovery, outcome)
    File.open(@lock_path, File::RDWR | File::CREAT, 0o600) do |lock|
      raise ArgumentError, "Ya hay un enriquecimiento de franquicias en curso." unless lock.flock(File::LOCK_EX | File::LOCK_NB)
      previous = Float(lock.read, exception: false)
      now = @clock.call.to_f
      raise ArgumentError, "Esperá al menos #{INTERVAL.to_i} segundos entre tandas." if previous && now - previous < INTERVAL

      # Record the attempt before any network access, including failed HTTP.
      lock.rewind
      lock.write(now.to_s)
      lock.truncate(lock.pos)
      lock.flush
      lock.fsync
      ids = entries.map(&:last).uniq
      matches = @provider.franchises(ids)
      raise CatalogMetadataClient::Unavailable, "Wikidata: lote incompleto" unless matches.is_a?(Hash) && matches.keys.sort == ids.sort

      # Only begin the DB transaction after the bounded provider response.
      # A checked snapshot and its grouping must commit together, otherwise
      # a later cursor traversal will skip a work whose saga was never saved.
      CatalogSaga.transaction(requires_new: true) do
        saved = entries.filter_map do |entry, id|
          entry.with_current_catalog_lock do
            next unless entry.available? && entry.catalog_imdb_id == id && pending?(entry, id)

            relation = matches.fetch(id)
            data = { "imdb_id" => id, "franchise" => relation }.compact
            entry if entry.record_catalog_metadata("wikidata_franchise", data, input_id: id)
          end
        end
        discovery.incorporate(saved.filter_map(&:reload_current_catalog_entry), schedule_editorial: false)
        outcome.merge(queried: ids.size, confirmed: saved.count { |entry| CatalogSagaRelationship.for(entry) })
      end
    end
  end

  private

  def pending?(entry, id)
    return false if CatalogSagaRelationship.for(entry)

    source = entry.imported_metadata["wikidata_franchise"]
    source.nil? || source["imdb_id"] != id
  end
end
