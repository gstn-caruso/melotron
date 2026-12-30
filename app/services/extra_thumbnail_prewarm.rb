# Explicit bounded preparation of first frames only for visible extras in the
# selected saga. No automatic discovery, no network, and no writes to source.
class ExtraThumbnailPrewarm
  MAX_LIMIT = 20

  def initialize(source: MediaSource.new, files: ->(entry, source) { MediaFiles.new(entry, source) })
    @source = source
    @files = files
  end

  def call(saga_id:, limit: 12)
    raise ArgumentError, "Límite entre 1 y #{MAX_LIMIT}." unless limit.is_a?(Integer) && (1..MAX_LIMIT).cover?(limit)

    saga = CatalogSaga.in_source_key(@source.key).find(saga_id)
    entries = saga.visible_members.select { |member| member.role == "extra" }.map(&:entry)
    cached = generated = failed = remaining = 0
    entries.each do |entry|
      files = @files.call(entry, @source)
      if files.cached_extra_thumbnail
        cached += 1
      elsif generated + failed >= limit
        remaining += 1
      else
        files.prewarm_extra_thumbnail
        files.cached_extra_thumbnail ? generated += 1 : failed += 1
      end
    end
    EpisodeThumbnailPrewarm::Result.new(cached, generated, failed, remaining)
  end
end
