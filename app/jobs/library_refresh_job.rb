class LibraryRefreshJob < ApplicationJob
  def perform(run_id)
    LibraryRefreshRun.find_by(id: run_id)&.perform(MediaSource.new)
  end
end
