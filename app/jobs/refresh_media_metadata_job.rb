class RefreshMediaMetadataJob < ApplicationJob
  def perform(source_key)
    source = MediaSource.new
    return unless source.key == source_key

    MediaProbe.new(source).refresh
    ImportCatalogMetadataJob.perform_later(source_key, "music")
  end
end
