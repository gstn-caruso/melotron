class MediaFileMetadata < ApplicationRecord
  belongs_to :media_item

  scope :current_revision, -> {
    joins(:media_item).where(<<~SQL)
      media_file_metadata.byte_size = media_items.byte_size
      AND media_file_metadata.file_modified_at = media_items.file_modified_at
    SQL
  }

  def current_for?(item)
    media_item_id == item.id && MediaFileRevision.of(self) == MediaFileRevision.of(item)
  end
end
