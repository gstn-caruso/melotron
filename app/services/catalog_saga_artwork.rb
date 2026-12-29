# Saga covers use only an explicitly indexed sidecar, a manual image or an
# already cached commercial poster. No frame extraction or provider fetch.
class CatalogSagaArtwork
  def initialize(entry)
    @entry = entry
  end

  def route_params
    return { cache: 1 } if ManualArtwork.path(@entry) || @entry.artwork_path.present?
    return { poster: 1, cache: 1 } if @entry.kind.in?(%w[movie series]) && CommercialPosters.path(@entry)
    return { fondo: 1, cache: 1 } if @entry.is_a?(MediaItem) && MediaFiles.new(@entry).cached_backdrop

    nil
  end
end
