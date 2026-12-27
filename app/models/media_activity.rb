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

  ProgressResult = Data.define(:status, :listen_count)

  def self.record_progress(profile:, media_item:, position:, duration:, completed:, playback_id: nil)
    position = bounded_time(position)
    duration = bounded_time(duration)
    completed ||= duration.positive? && position.fdiv(duration) >= 0.96

    activities = profile.media_activities
    if position.zero? && !completed
      activity = activities.played.find_by(media_item: media_item)
      return ProgressResult.new(:ignored, nil) unless activity
    end

    activity ||= activities.create_or_find_by!(media_item: media_item)
    activity.record_progress!(position: position, duration: duration, completed: completed, playback_id: playback_id)
  end

  def self.bounded_time(value)
    value&.finite? ? value.clamp(0, 30.days.to_i) : 0
  end
  private_class_method :bounded_time

  def record_progress!(position:, duration:, completed:, playback_id:)
    with_lock do
      now = Time.current
      listened = media_item.audio? && completed
      record_listen(playback_id) if listened
      self.completed_at ||= now if completed
      update!(position: duration.positive? ? position.clamp(0, duration) : position,
        duration: duration, completed: completed, played_at: now)

      ProgressResult.new(listened ? :listen : :progress, (track_listens.count if listened && playback_id))
    end
  end

  def percent
    return 0 unless duration.positive?

    (position / duration * 100).clamp(0, 100).round
  end

  private

  def record_listen(playback_id)
    if playback_id
      track_listens.find_or_create_by!(playback_id: playback_id)
    elsif !completed?
      track_listens.create!
    end
  end
end
