class Playlist < ApplicationRecord
  self.table_name = "music_playlists"
  class LimitExceeded < StandardError; end
  MAX_ITEMS = 1000
  MAX_TRACKS = MAX_ITEMS # compatibility with the existing audio import API

  belongs_to :profile
  has_many :entries, -> { order(:position) }, class_name: "PlaylistEntry", foreign_key: :music_playlist_id,
    inverse_of: :playlist, dependent: :delete_all

  scope :in_source, ->(source) { where(source_key: source.key) }

  normalizes :title, with: ->(title) { title.strip }
  validates :title, presence: true, length: { maximum: 120 }, format: { without: /[[:cntrl:]]/ }
  validates :source_key, presence: true

  # Existing audio forms and URLs use this public compatibility key.
  def self.model_name
    @model_name ||= ActiveModel::Name.new(self, nil, "MusicPlaylist")
  end

  # Only the current audio player can consume an ordered playlist. This
  # policy stays explicit until video or mixed playback is implemented.
  def accepts?(item)
    item&.audio? && item.available? && item.source_key == source_key
  end

  def playback_id
    "playlist-#{id}-#{updated_at.utc.iso8601(6)}"
  end

  def append_items(items)
    with_lock do
      raise LimitExceeded if entries.count + items.size > MAX_ITEMS

      position = entries.maximum(:position).to_i
      items.each do |item|
        entries.create!(media_item: item, position: position += 1)
      end
      touch if items.any?
    end
  end

  alias_method :append_tracks, :append_items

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
