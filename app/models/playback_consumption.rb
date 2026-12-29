class PlaybackConsumption < ApplicationRecord
  belongs_to :media_activity

  # Called while the parent activity is locked. A retry or an older cumulative
  # observation never increases recorded time a second time.
  def self.record!(activity, observation)
    observation.months.each do |month, milliseconds|
      record = activity.playback_consumptions.find_or_initialize_by(playback_id: observation.id, month: month)
      record.update!(milliseconds: milliseconds) if milliseconds > record.milliseconds.to_i
    end
  end
end
