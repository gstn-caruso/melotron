class MediaRating < ApplicationRecord
  belongs_to :profile
  belongs_to :media_item, optional: true
  belongs_to :media_collection, class_name: "CatalogGroup", optional: true

  validates :rating, inclusion: { in: MediaActivity::RATINGS }

  def self.parse(value)
    rating = Float(value, exception: false)
    rating if MediaActivity::RATINGS.include?(rating)
  end
end
