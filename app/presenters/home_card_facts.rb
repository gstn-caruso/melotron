# Two deliberately small facts on the themed Home work card. A series'
# total duration is not a movie duration; no estimate from chapter count.
class HomeCardFacts
  GENRES = {
    "action" => "action", "accion" => "action", "adventure" => "adventure", "aventura" => "adventure",
    "comedy" => "comedy", "comedia" => "comedy", "drama" => "drama",
    "horror" => "horror", "terror" => "horror", "thriller" => "thriller", "suspense" => "thriller", "suspenso" => "thriller",
    "crime" => "crime", "crimen" => "crime", "policial" => "crime", "mystery" => "mystery", "misterio" => "mystery",
    "fantasy" => "fantasy", "fantasia" => "fantasy", "sci fi" => "science_fiction", "science fiction" => "science_fiction", "ciencia ficcion" => "science_fiction",
    "romance" => "romance", "animation" => "animation", "animacion" => "animation", "documentary" => "documentary", "documental" => "documentary",
    "history" => "history", "historia" => "history", "biography" => "biography", "biografia" => "biography"
  }.freeze

  def initialize(entry)
    @entry = entry
  end

  def genre
    genre = @entry.catalog_genres.flat_map { |value| value.split(/[\/|;,]/) }.map(&:strip).find(&:present?)
    key = GENRES[MediaText.normalize(genre)] if genre
    key ? I18n.t("home.card_genres.#{key}") : genre
  end

  def duration
    return unless @entry.is_a?(MediaItem) && @entry.kind.in?(%w[movie video])

    ScreenDurationLabel.for(local_minutes || imdb_minutes)
  end

  private

  def local_minutes
    saved = @entry.file_metadata
    return unless saved&.current_for?(@entry) && saved.data.is_a?(Hash)

    seconds = Float(saved.data.dig("format", "duration"), exception: false)
    [(seconds / 60).round, 1].max if seconds&.finite? && seconds.positive?
  end

  def imdb_minutes
    return unless @entry.kind == "movie"

    match = @entry.official_imdb_match
    id = match&.imdb_id || @entry.manually_confirmed_imdb_id
    return unless id && @entry.catalog_imdb_id == id

    snapshot = @entry.imported_metadata.fetch("imdb", {})
    raw = snapshot["runtime_minutes"] if snapshot["input_id"] == id && snapshot["match_identity"] == @entry.imdb_match_identity
    raw if raw.is_a?(Integer) && raw.positive?
  end
end
