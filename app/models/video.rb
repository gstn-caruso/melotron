class Video < MediaItem
  def self.sti_name = "video"

  def video_preferences_supported? = true
  def screen_feedback_supported? = !!ExtraVideo.new(self).extra?
end
