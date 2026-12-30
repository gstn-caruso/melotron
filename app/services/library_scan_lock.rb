# The scan and declarations both change indexed collection membership. Use
# the same host-wide lock before either reads grouping or starts a DB write.
class LibraryScanLock
  class Busy < StandardError; end

  def self.synchronize
    File.open(Rails.root.join("storage", "library-scan.lock"), "w") do |lock|
      raise Busy, I18n.t("messages.source_scan_busy") unless lock.flock(File::LOCK_EX | File::LOCK_NB)

      yield
    end
  end
end
