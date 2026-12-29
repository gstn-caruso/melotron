class MusicPlaylistEntry < ApplicationRecord
  belongs_to :music_playlist
  belongs_to :track, class_name: "MediaItem", foreign_key: :media_item_id

  validates :position, numericality: { only_integer: true, greater_than: 0 }
  validate :local_audio_track, on: :create

  private

  def local_audio_track
    return if track&.audio? && track.available? && track.source_key == music_playlist&.source_key

    errors.add(:track, :invalid)
  end
end
