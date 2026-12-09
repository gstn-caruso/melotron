class MediaActivity < ApplicationRecord
  belongs_to :profile
  belongs_to :media_item

  scope :played, -> { where.not(played_at: nil) }

  RATINGS = (1..10).map { |step| step / 2.0 }.freeze
  validates :rating, inclusion: { in: RATINGS }, allow_nil: true
  validates :review, length: { maximum: 10_000 }, allow_nil: true

  def percent
    return 0 unless duration.positive?

    (position / duration * 100).clamp(0, 100).round
  end
end
