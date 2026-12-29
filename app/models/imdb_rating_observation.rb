class ImdbRatingObservation < ApplicationRecord
  validates :imdb_id, format: { with: ImdbItems::ID }
  validates :observed_at, :observed_on, presence: true
  validates :rating, numericality: { in: 1..10 }
  validates :votes, numericality: { only_integer: true, greater_than: 0 }

  scope :for_title, ->(imdb_id) { where(imdb_id: imdb_id) }
end
