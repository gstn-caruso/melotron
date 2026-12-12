class MediaActivity < ApplicationRecord
  belongs_to :profile
  belongs_to :media_item
  has_many :track_listens, dependent: :delete_all

  attribute :listen_count, :integer, default: 0
  attribute :last_listened_at, :datetime

  scope :played, -> { where.not(played_at: nil) }
  scope :with_listen_totals, -> {
    left_joins(:track_listens).group(:id)
      .select("media_activities.*", "COUNT(track_listens.id) AS listen_count", "MAX(track_listens.created_at) AS last_listened_at")
  }
  scope :listened, -> { with_listen_totals.having("COUNT(track_listens.id) > 0") }

  RATINGS = (1..10).map { |step| step / 2.0 }.freeze
  validates :rating, inclusion: { in: RATINGS }, allow_nil: true
  validates :review, length: { maximum: 10_000 }, allow_nil: true

  def record_listen(playback_id)
    if playback_id
      track_listens.find_or_create_by!(playback_id: playback_id)
    elsif !completed?
      track_listens.create!
    end
  end

  def percent
    return 0 unless duration.positive?

    (position / duration * 100).clamp(0, 100).round
  end
end
