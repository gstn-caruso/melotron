class LibraryController < ApplicationController
  def show
    @media_source = source
    @counts = items.group(:category).count.sort_by { |category, _| MediaText.normalize(category) }
    @last_scan = items.maximum(:updated_at)
    begin
      source.root if source.configured?
      @reachable = source.configured?
    rescue MediaSource::Unavailable => error
      @source_error = error.message
    end
  end

  def scan
    count = LibraryScan.new(source).call
    RefreshMediaMetadataJob.perform_later(source.key)
    ImportCommercialPostersJob.perform_later(source.key)
    ImportCatalogMetadataJob.perform_later(source.key, "films")
    ImportCatalogMetadataJob.perform_later(source.key, "series")
    redirect_to library_path, notice: t("messages.library_scanned", count: count, formatted_count: view_context.number_with_delimiter(count))
  rescue LibraryScan::Busy, MediaSource::Unavailable => error
    redirect_to library_path, alert: error.message
  end
end
