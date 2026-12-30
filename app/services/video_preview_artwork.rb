# A useful frame is a fallback, never a replacement for an owner's artwork.
# The catalogue checks indexed evidence and cache only; delivery may read an
# indexed sidecar, but never extracts a frame on an HTTP request.
class VideoPreviewArtwork
  def initialize(entry, source: MediaSource.new, extra: false)
    @entry, @source, @extra = entry, source, extra
  end

  def available?
    own_cache.present? || indexed_own_artwork? || fallback_path.present?
  end

  def path
    manual_cover || indexed_path || commercial_cover || fallback_path
  end

  def own_cover?
    manual_cover.present? || indexed_path.present? || commercial_cover.present?
  end

  def frame_needed?
    !own_cover? && !fallback_path
  end

  # The index has just recorded these sidecars. In the enqueue phase do not
  # open the source again; the worker independently validates before decoding.
  def request_needed?(verify_index: false)
    !own_cache && !(verify_index ? indexed_path : indexed_own_artwork?) && !fallback_path
  end

  private

  def files = @files ||= MediaFiles.new(@entry, @source)

  def own_cache
    manual_cover || commercial_cover
  end

  def manual_cover = ManualArtwork.path(@entry)
  def commercial_cover
    CommercialPosters.path(@entry) if @entry.kind == "movie"
  end

  def indexed_own_artwork?
    return false if @entry.artwork_path.blank?
    return true unless @extra || @entry.kind == "episode"

    # A generic poster/folder image shared by a directory of bonus clips
    # is not proof of an individual extra's cover.
    return false unless File.dirname(@entry.artwork_path) == File.dirname(@entry.relative_path)

    stem = File.basename(@entry.relative_path, File.extname(@entry.relative_path))
    artwork_stem = File.basename(@entry.artwork_path, File.extname(@entry.artwork_path))
    [stem, "#{stem}-poster"].any? { |name| name.casecmp?(artwork_stem) }
  end

  def indexed_path
    return unless @source.key == @entry.source_key && indexed_own_artwork?

    path = @source.file(@entry.artwork_path)
    header = File.binread(path, 12)
    path if header.start_with?("\x89PNG\r\n\x1A\n".b, "\xFF\xD8\xFF".b) ||
      (header.start_with?("RIFF") && header.byteslice(8, 4) == "WEBP")
  rescue MediaSource::Unavailable, SystemCallError
    nil
  end

  def fallback_path
    files.cached_extra_thumbnail || (files.cached_thumbnail unless @extra)
  end
end
