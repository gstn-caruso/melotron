class PersonalCollectionEntry < ApplicationRecord
  belongs_to :personal_collection
  belongs_to :media_item, optional: true
  belongs_to :media_collection, optional: true

  validates :position, numericality: { only_integer: true, greater_than: 0 }

  def title_entry
    media_item || media_collection
  end

  def available_for?(source)
    title = title_entry
    title&.available? && title.source_key == source.key
  end
end
