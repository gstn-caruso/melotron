class FilmSource < ApplicationRecord
  belongs_to :media_item, optional: true
  belongs_to :media_collection, optional: true

  def self.letterboxd_rating(value)
    rating = Float(value, exception: false)
    rating if rating&.between?(0.5, 5.0)
  end
end
