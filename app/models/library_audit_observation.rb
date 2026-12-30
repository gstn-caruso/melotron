class LibraryAuditObservation < ApplicationRecord
  belongs_to :media_item

  scope :current_revision, -> {
    joins(:media_item).where(<<~SQL)
      library_audit_observations.byte_size = media_items.byte_size
      AND library_audit_observations.file_modified_at = media_items.file_modified_at
    SQL
  }

  def self.record_check(item, revision:, status:, checksum: nil)
    record_for(item, revision) do |observation|
      observation.assign_attributes(status: status, checked_at: Time.current)
      if checksum
        observation.assign_attributes(sha256: checksum, checksum_checked_at: Time.current)
      elsif status == "changed"
        observation.assign_attributes(sha256: nil, checksum_checked_at: nil)
      end
    end
  end

  def self.record_playback_failure(item, revision:)
    record_for(item, revision) do |observation|
      observation.playback_failed_at = Time.current
    end
  rescue ActiveRecord::ActiveRecordError => error
    Rails.logger.warn("Library audit playback observation failed: #{error.class}")
    false
  end

  def self.record_for(item, revision)
    item.with_current_catalog_lock do
      next false unless MediaFileRevision.of(item) == revision

      observation = find_or_initialize_by(media_item: item)
      if observation.new_record? || MediaFileRevision.of(observation) != revision
        observation.assign_attributes(byte_size: revision.byte_size, file_modified_at: revision.file_modified_at,
          status: nil, checked_at: nil, sha256: nil, checksum_checked_at: nil, playback_failed_at: nil)
      end
      yield observation
      observation.save!
      true
    end
  end
  private_class_method :record_for
end
