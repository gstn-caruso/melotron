class LibraryController < ApplicationController
  def show
    @media_source = source
    @refresh_run = LibraryRefreshRun.latest(source)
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
    run = LibraryRefreshRun.request!(source)
    run.enqueue
    if run.failed?
      redirect_to library_path, alert: run.error_message
    else
      redirect_to library_path, notice: t("messages.library_refresh_requested")
    end
  rescue LibraryScan::Busy, MediaSource::Unavailable => error
    redirect_to library_path, alert: error.message
  end
end
