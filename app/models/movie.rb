class Movie < MediaItem
  def self.sti_name = "movie"

  before_save :allocate_movie_slug, if: -> { new_record? || movie_slug.nil? }

  def video_preferences_supported? = true
  def screen_feedback_supported? = true

  def film_synopsis
    wikipedia = wikipedia_synopsis_current? ? wikipedia_synopses.fetch("translations") : {}

    [I18n.locale.to_s, "en"].uniq.each do |language|
      local_text = localized_descriptions[language].presence
      return { "text" => local_text, "language" => language } if local_text
      return wikipedia[language] if wikipedia[language].present?
    end

    return { "text" => description } if description.present?

    catalog_wikipedia_synopsis
  end

  def wikipedia_synopsis_current?
    return false unless wikipedia_synopses["identity"] == imdb_identity

    manual_id = manually_confirmed_imdb_id
    stored_id = wikipedia_synopses["imdb_id"]
    !imdb_candidate_rejected?(stored_id) && (manual_id.nil? || stored_id == manual_id)
  end

  private

  def allocate_movie_slug
    self.movie_slug = MovieSlug.allocate(self)
  end
end
