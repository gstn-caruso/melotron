class Track < MediaItem
  def self.sti_name = "track"

  def audio? = true
end
