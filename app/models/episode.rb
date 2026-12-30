class Episode < MediaItem
  def self.sti_name = "episode"

  def video_preferences_supported? = true
  def screen_feedback_supported? = true

  def series_or_self
    return self unless series&.available? && series.source_key == source_key

    series
  end

  def local_imdb_id
    return imdb_id if imdb_id && imdb_id != media_collection&.local_imdb_id

    ImdbItems.id_from(File.basename(relative_path))
  end
end
