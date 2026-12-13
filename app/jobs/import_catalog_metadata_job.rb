class ImportCatalogMetadataJob < ApplicationJob
  def perform(source_key, kind)
    source = MediaSource.new
    CatalogMetadataImport.new(source).refresh(kind) if source.key == source_key
  end
end
