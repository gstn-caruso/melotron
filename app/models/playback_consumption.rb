class PlaybackConsumption < ApplicationRecord
  belongs_to :media_activity

  # Called while the parent activity is locked. A retry or an older cumulative
  # observation never increases recorded time a second time.
  def self.record!(activity, observation)
    advanced = false
    observation.months.each do |month, milliseconds|
      record = activity.playback_consumptions.find_or_initialize_by(playback_id: observation.id, month: month)
      if milliseconds > record.milliseconds.to_i
        record.update!(milliseconds: milliseconds)
        advanced = true
      end
    end
    advanced
  end
end
