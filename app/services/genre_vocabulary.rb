class GenreVocabulary
  SCREEN = {
    action_adventure: ["action", "accion", "adventure", "aventura", "action adventure", "accion y aventura"],
    comedy: ["comedy", "comedia"],
    suspense: ["thriller", "suspense", "suspenso", "mystery", "misterio", "crime", "crimen", "policial"],
    sci_fi_fantasy: ["science fiction", "sci fi", "ciencia ficcion", "fantasy", "fantasia", "sci fi fantasy", "ciencia ficcion y fantasia"],
    drama: ["drama"],
    documentary: ["documentary", "documental"],
    horror: ["horror", "terror"],
    animation: ["animation", "animacion"],
    romance: ["romance", "romantica", "romantico"]
  }.freeze
  SCREEN_KEYS = SCREEN.flat_map { |key, names| names.map { |name| [name, key] } }.to_h.freeze

  def self.names(genres)
    genres.flat_map { |genre| genre.split(/[\/|;,]/) }.map { |genre| MediaText.normalize(genre) }.reject(&:blank?)
  end

  def self.editorial_keys(genres)
    names(genres).filter_map { |name| SCREEN_KEYS[name] }.uniq
  end
end
