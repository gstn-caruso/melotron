# Saga covers use only an explicitly indexed sidecar, a manual image or an
# already cached commercial poster. No frame extraction or provider fetch.
class CatalogSagaArtwork
  def initialize(entry)
    @entry = entry
  end

  # Explicit local artwork and verified/commercial poster cache are covers;
  # a previously cached video frame is only a landscape fallback.
  def cover_route_params(verified_source: nil)
    return { cache: 1 } if ManualArtwork.path(@entry)
    return { cache: 1 } if indexed_cover?(verified_source)
    return { poster: 1, cache: 1 } if @entry.kind.in?(%w[movie series]) && CommercialPosters.path(@entry)

    nil
  end

  def route_params
    cover_route_params || cached_frame_route
  end

  private

  def indexed_cover?(verified_source)
    return false unless @entry.artwork_path.present?
    return true unless verified_source

    verified_source.file(@entry.artwork_path).present?
  rescue MediaSource::Unavailable
    false
  end

  def cached_frame_route
    return unless @entry.is_a?(MediaItem)

    files = MediaFiles.new(@entry)
    return { video_preview: 1 } if files.cached_extra_thumbnail
    return { fondo: 1, cache: 1 } if files.cached_backdrop
    return { thumbnail: 1 } if @entry.kind == "episode" && files.cached_thumbnail
    { cache: 1 } if !@entry.audio? && files.cached_artwork
  end
end
