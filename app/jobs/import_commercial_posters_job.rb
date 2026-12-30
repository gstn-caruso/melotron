class ImportCommercialPostersJob < ApplicationJob
  GLOBAL = Object.new.freeze
  private_constant :GLOBAL

  def perform(source_key, saga_ids = GLOBAL)
    source = MediaSource.new
    return unless source.key == source_key

    imported = if saga_ids.equal?(GLOBAL)
      poster_importer(source).import
    else
      CatalogSagaCoverImport.new(source, posters: poster_importer(source)).call(saga_ids)
    end
    CatalogBackgroundRequests.notify_source(source.key) if imported.is_a?(Integer) && imported.positive?
    imported
  end

  private

  def poster_importer(source)
    CommercialPosters.new(source)
  end
end
