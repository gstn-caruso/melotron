# Reuse only existing visual cache. The bounded collection fallback never
# scans the library, probes the source, or generates a frame.
class CachedWorkArtwork
  CANDIDATE_LIMIT = 8

  def initialize(entry, source: MediaSource.new)
    @entry, @source = entry, source
  end

  def path
    if @entry.is_a?(MediaCollection)
      @entry.available_items.limit(CANDIDATE_LIMIT).each do |item|
        files = MediaFiles.new(item, @source)
        cached = files.cached_extra_thumbnail || files.cached_thumbnail
        return cached if cached
      end
      nil
    elsif !@entry.audio?
      files = MediaFiles.new(@entry, @source)
      files.cached_extra_thumbnail || files.cached_thumbnail
    end
  end
end
