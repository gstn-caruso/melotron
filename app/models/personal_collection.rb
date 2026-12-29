class PersonalCollection < ApplicationRecord
  belongs_to :profile
  has_many :entries, -> { order(:position, :id) }, class_name: "PersonalCollectionEntry", dependent: :delete_all

  normalizes :name, with: ->(value) { value.strip }
  validates :name, presence: true, length: { maximum: 80 }, uniqueness: { scope: :profile_id, case_sensitive: false }

  def available_entries(source)
    entries.includes(:media_item, :media_collection).select { |entry| entry.available_for?(source) }
  end

  def add(title, source:)
    with_lock do
      title.reload
      raise ActiveRecord::RecordNotFound unless title.available? && title.source_key == source.key

      key = case title
      when MediaItem then :media_item
      when MediaCollection then :media_collection
      else raise ArgumentError, "Tipo de contenido no compatible"
      end
      entries.find_or_create_by!(key => title) do |entry|
        entry.position = entries.maximum(:position).to_i + 1
      end
    end
  end

  def move(entry_id, direction, source:)
    offset = { "up" => -1, "down" => 1 }.fetch(direction)
    with_lock do
      visible = available_entries(source)
      index = visible.index { |entry| entry.id == entry_id }
      raise ActiveRecord::RecordNotFound unless index

      target = index + offset
      return visible[index] unless target.between?(0, visible.size - 1)

      entry, neighbor = visible.values_at(index, target)
      old_position = entry.position
      entry.update!(position: neighbor.position)
      neighbor.update!(position: old_position)
      entry
    end
  end

  def remove(entry_id)
    with_lock { entries.find(entry_id).destroy! }
  end
end
