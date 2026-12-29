class MusicPlaylist < ApplicationRecord
  class LimitExceeded < StandardError; end
  MAX_TRACKS = 1000

  belongs_to :profile
  has_many :entries, -> { order(:position) }, class_name: "MusicPlaylistEntry", dependent: :delete_all

  scope :in_source, ->(source) { where(source_key: source.key) }

  normalizes :title, with: ->(title) { title.strip }
  validates :title, presence: true, length: { maximum: 120 }, format: { without: /[[:cntrl:]]/ }
  validates :source_key, presence: true

  def playback_id
    "playlist-#{id}-#{updated_at.utc.iso8601(6)}"
  end

  def append_tracks(tracks)
    with_lock do
      raise LimitExceeded if entries.count + tracks.size > MAX_TRACKS

      position = entries.maximum(:position).to_i
      tracks.each do |track|
        entries.create!(track: track, position: position += 1)
      end
      touch if tracks.any?
    end
  end

  def move_entry(id, direction)
    with_lock do
      ordered = entries.to_a
      entry = entries.find(id)
      index = ordered.index { |candidate| candidate.id == entry.id }
      destination = index + direction
      if destination.between?(0, ordered.size - 1) && destination != index
        neighbor = ordered.fetch(destination)
        previous, target = entry.position, neighbor.position
        entry.update!(position: ordered.last.position + 1)
        neighbor.update!(position: previous)
        entry.update!(position: target)
        touch
      end
    end
  end

  def remove_entry(id)
    with_lock do
      entries.find(id).destroy!
      touch
    end
  end
end
