class LibraryAuditJob < ApplicationJob
  def perform(run_id)
    LibraryAuditRun.find_by(id: run_id)&.perform(MediaSource.new)
  end
end
