# Explicit work covers only: manual, indexed sidecar, or commercial cache.
# Both selection and HTTP delivery use this resolver, never a cached video frame.
class CatalogCoverArtwork
  def initialize(entry, source:)
    @entry, @source = entry, source
  end

  def path
    return unless @entry.available? && @entry.source_key == @source.key && %w[movie series].include?(@entry.kind)

    manual = ManualArtwork.path(@entry)
    return manual if ArtworkImageSignature.valid?(manual)

    indexed = indexed_path
    return indexed if ArtworkImageSignature.valid?(indexed)

    commercial = CommercialPosters.path(@entry)
    commercial if ArtworkImageSignature.valid?(commercial)
  end

  private

  def indexed_path
    @source.file(@entry.artwork_path) if @entry.artwork_path.present?
  rescue MediaSource::Unavailable
    nil
  end
end
