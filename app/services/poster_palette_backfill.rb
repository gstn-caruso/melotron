# Explicit initial local preparation; limit applies only to actual missing
# cached posters. No remote lookup, catalogue re-scan or media decoding.
class PosterPaletteBackfill
  MAX_BATCH = 20

  def initialize(source)
    @source = source
  end

  def call(apply: false, limit: MAX_BATCH)
    raise ArgumentError, "Límite entre 1 y #{MAX_BATCH}" unless limit.is_a?(Integer) && (1..MAX_BATCH).cover?(limit)

    result = { cached: 0, missing: 0, prepared: 0, failed: 0 }
    [MediaItem.in_source(@source).where(kind: "movie"), MediaCollection.in_source(@source).where(kind: "series")].each do |scope|
      scope.with_catalog_metadata_identities.find_each(batch_size: 100) do |entry|
        cache = CachedPosterPalette.new(entry)
        next unless cache.available?
        if cache.palette
          result[:cached] += 1
          next
        end

        result[:missing] += 1
        next unless apply && result[:prepared] + result[:failed] < limit

        result[cache.prepare ? :prepared : :failed] += 1
      end
    end
    result
  end
end
