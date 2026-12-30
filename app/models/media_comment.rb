class MediaComment < ApplicationRecord
  MAX_LENGTH = 2_000

  belongs_to :profile
  belongs_to :media_item, optional: true
  belongs_to :media_collection, class_name: "CatalogGroup", optional: true

  normalizes :body, with: ->(body) { body.strip }
  validates :body, presence: true, length: { maximum: MAX_LENGTH }
end
