# One bounded explicit batch on existing local synopsis evidence; no provider.
class BriefSynopsisBackfill
  MAX_BATCH = 50

  def initialize(source)
    @source = source
  end

  def call(apply: false, limit: MAX_BATCH)
    raise ArgumentError, "Límite entre 1 y #{MAX_BATCH}" unless limit.is_a?(Integer) && (1..MAX_BATCH).cover?(limit)

    result = { pending: 0, prepared: 0 }
    scopes = [
      MediaItem.in_source(@source).where(kind: %w[movie episode video]),
      MediaCollection.in_source(@source).where(kind: %w[series album])
    ]
    scopes.each do |scope|
      scope.with_catalog_metadata_identities.find_each(batch_size: 100) do |entry|
        publication = BriefSynopsis.new(entry)
        next unless publication.needs_prepare?

        result[:pending] += 1
        result[:prepared] += 1 if apply && result[:prepared] < limit && publication.prepare
      end
    end
    result
  end
end
