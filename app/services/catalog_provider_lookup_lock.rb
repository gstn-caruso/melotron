# Manual catalogue imports and daily/bootstrap enrichment share one exclusive
# provider-access window. No waiting worker holds a DB transaction or network
# connection while another enrichment run is active.
class CatalogProviderLookupLock
  class Busy < StandardError; end

  def self.synchronize
    path = Rails.root.join("storage", "catalog-provider-lookup.lock")
    File.open(path, "a") do |lock|
      raise Busy, "Ya hay un enriquecimiento de metadatos en curso." unless lock.flock(File::LOCK_EX | File::LOCK_NB)

      yield
    end
  end
end
