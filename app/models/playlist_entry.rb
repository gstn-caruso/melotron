class PlaylistEntry < ApplicationRecord
  self.table_name = "music_playlist_entries"

  belongs_to :playlist, foreign_key: :music_playlist_id, inverse_of: :entries
  belongs_to :media_item

  validates :position, numericality: { only_integer: true, greater_than: 0 }
  validate :accepted_item, on: :create

  # Legacy reader used by earlier audio clients.
  def track = media_item
  def track=(item)
    self.media_item = item
  end

  private

  def accepted_item
    errors.add(:media_item, :invalid) unless playlist&.accepts?(media_item)
  end
end
