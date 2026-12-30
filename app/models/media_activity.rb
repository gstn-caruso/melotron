class MediaActivity < ApplicationRecord
  belongs_to :profile
  belongs_to :media_item
  has_many :track_listens, dependent: :delete_all
  has_many :playback_consumptions, dependent: :delete_all

  scope :continue_watching, -> { where(completed: false, continue_dismissed: false, manual_watched: [nil, false]).where("position > 0") }

  attribute :listen_count, :integer, default: 0
  attribute :last_listened_at, :datetime

  scope :played, -> { where.not(played_at: nil) }
  scope :with_listen_totals, -> {
    left_joins(:track_listens).group(:id)
      .select("media_activities.*", "COUNT(track_listens.id) AS listen_count", "MAX(track_listens.created_at) AS last_listened_at")
  }
  scope :listened, -> { with_listen_totals.having("COUNT(track_listens.id) > 0") }

  RATINGS = (1..10).map { |step| step / 2.0 }.freeze
  validates :movie_reaction, inclusion: { in: %w[liked disliked] }, allow_nil: true
  validates :rating, inclusion: { in: RATINGS }, allow_nil: true
  validates :review, length: { maximum: 10_000 }, allow_nil: true

  ProgressResult = Data.define(:status, :listen_count)

  def self.record_progress(profile:, media_item:, position:, duration:, completed:, playback_id: nil, stamp: nil, revision: 0, consumption: nil, report: nil)
    position = bounded_time(position)
    duration = bounded_time(duration)

    activities = profile.media_activities
    if position.zero? && !report&.played?
      activity = activities.played.find_by(media_item: media_item)
      return ProgressResult.new(:ignored, nil) unless activity || stamp
    end

    activity ||= activities.create_or_find_by!(media_item: media_item)
    activity.record_progress!(position: position, duration: duration, completed: completed, playback_id: playback_id, stamp: stamp, revision: revision, consumption: consumption, report: report)
  end

  def self.bounded_time(value)
    value&.finite? ? value.clamp(0, 30.days.to_i) : 0
  end
  private_class_method :bounded_time

  def record_progress!(position:, duration:, completed:, playback_id:, stamp: nil, revision: 0, consumption: nil, report: nil)
    with_lock do
      # A recognized extra video can receive a manual watch operation. A
      # positive revision records that capability even if its role is later
      # edited, and avoids re-querying the saga on each progress heartbeat.
      screen = MediaItem::SCREEN_KINDS.include?(media_item.kind) ||
        (media_item.kind == "video" && progress_revision.positive?)
      return ProgressResult.new(:ignored, nil) if screen && revision != progress_revision
      progress = report&.progress_for(media_item, duration)
      return ProgressResult.new(:ignored, nil) if screen && position.zero? && !progress&.played? && (continue_dismissed? || !manual_watched.nil?)

      advanced = PlaybackConsumption.record!(self, consumption) if consumption
      now = Time.current
      if stamp && !stamp.newer_than?(progress_stamp)
        # Previously measured late completion can record its own listen, but
        # cannot overwrite the active session's resume point or coverage.
        complete = progress&.complete?
        listened = media_item.audio? && complete
        record_listen(progress.playback_id) if listened
        self.completed_at ||= now if complete
        self.played_at ||= now if advanced || (!consumption && complete)
        save! if changed?
        return ProgressResult.new(:ignored, (track_listens.count if listened))
      end

      # A seek/end flag does not prove viewing. Only actual covered intervals
      # tied to the current file duration may mark a playback complete.
      completed = record_played_progress(progress, position)
      listened = media_item.audio? && completed
      record_listen(progress.playback_id) if listened
      self.completed_at ||= now if completed
      self.played_at ||= now if advanced
      self.progress_session, self.progress_sequence = stamp.session, stamp.sequence if stamp
      if position.zero? && !completed && played_at.nil?
        # Retain the ordering marker without adding an unplayed item to the history.
        save! if changed?
        return ProgressResult.new(:ignored, nil)
      end

      if screen && position.positive?
        self.continue_dismissed = false
        self.manual_watched = nil if completed || manual_watched?
      end
      update!(position: duration.positive? ? position.clamp(0, duration) : position,
        duration: duration, completed: completed, played_at: (!consumption || advanced ? now : played_at))

      ProgressResult.new(listened ? :listen : :progress, (track_listens.count if listened))
    end
  end

  def watched?
    manual_watched.nil? ? (completed? || completed_at.present?) : manual_watched
  end

  def resume_position
    position unless completed? || manual_watched?
  end

  def continuing?
    position.positive? && !completed? && !continue_dismissed? && !manual_watched?
  end

  def change_watch_state!(operation)
    with_lock do
      case operation
      when "dismiss" then self.continue_dismissed = true
      when "watched" then self.manual_watched = true
      when "unwatched"
        self.manual_watched = false
        self.playback_coverage = {}
      else raise ArgumentError, "Unknown watch operation"
      end
      if changed?
        self.progress_revision += 1
        save!
      end
    end
  end

  def percent
    return 0 unless duration.positive?

    (position / duration * 100).clamp(0, 100).round
  end

  private

  def record_played_progress(progress, position)
    return false unless progress

    progress = progress.continuing_from(playback_coverage, previous_position: self.position,
      position: position, completed: completed?)
    self.playback_coverage = progress.to_h
    progress.complete?
  end

  def progress_stamp
    PlaybackProgressStamp.new(progress_session, progress_sequence) if progress_session && progress_sequence
  end

  def record_listen(playback_id)
    if playback_id
      track_listens.find_or_create_by!(playback_id: playback_id)
    elsif !completed?
      track_listens.create!
    end
  end
end
