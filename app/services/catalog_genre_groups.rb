class CatalogGenreGroups
  MUSIC = {
    jazz_blues: ["jazz", "blues", "big band", "swing", "bebop"],
    rock: ["rock", "metal", "punk", "new wave", "grunge", "aor", "prog"],
    soul_funk: ["soul", "funk", "r b", "rnb", "rhythm and blues", "gospel", "disco", "motown"],
    hip_hop: ["hip hop", "rap", "trap"],
    electronic: ["electronic", "electronica", "electro", "house", "techno", "ambient", "trance", "dance", "trip hop", "synthwave", "idm"],
    pop: ["pop", "ballad", "balada", "brill building"],
    folk_latin: ["folk", "folklore", "folclore", "latin", "latino", "latina", "tango", "salsa",
      "cumbia", "samba", "bossa nova", "reggae", "ska", "reggaeton", "singer songwriter", "cantautor", "world"],
    classical: ["classical", "clasica", "baroque", "barroca", "opera", "chamber", "orchestral", "symphonic"],
    soundtrack: ["soundtrack", "score", "banda sonora", "bandes originales", "film", "musical"]
  }.freeze

  ALTERNATIVE_ROCK = ["alternative", "alternativo", "indie", "alternative indie", "alternative en indie"].freeze

  SCREEN = GenreVocabulary::SCREEN.merge(
    action_adventure: GenreVocabulary::SCREEN.fetch(:action_adventure) + ["western", "martial arts", "samurai", "superhero"],
    comedy: GenreVocabulary::SCREEN.fetch(:comedy) + ["satire", "satirical", "tragicomedy"],
    suspense: GenreVocabulary::SCREEN.fetch(:suspense) + ["noir", "police procedural", "gangster", "heist"],
    sci_fi_fantasy: GenreVocabulary::SCREEN.fetch(:sci_fi_fantasy) + ["cyberpunk", "dystopian", "post apocalyptic"],
    drama: GenreVocabulary::SCREEN.fetch(:drama) + ["melodrama", "history", "historical", "biography", "biographical", "war", "belica"],
    horror: GenreVocabulary::SCREEN.fetch(:horror) + ["vampire", "slasher", "splatter"],
    animation: GenreVocabulary::SCREEN.fetch(:animation) + ["animated", "anime", "animada"],
    romance: GenreVocabulary::SCREEN.fetch(:romance) + ["romantic"],
    family: ["family", "familia", "familiar", "children", "infantil"],
    anime: ["anime", "animes", "japanese animation"]
  ).freeze

  def initialize(music:)
    @music = music
    families = music ? MUSIC : SCREEN
    @patterns = families.transform_values { |names| /\b(?:#{Regexp.union(names).source})\b/ }
  end

  def keys(genres)
    names = GenreVocabulary.names(genres)
    groups = names.flat_map do |name|
      next [:rock] if @music && ALTERNATIVE_ROCK.include?(name)

      matches = @patterns.filter_map { |key, pattern| key if pattern.match?(name) }
      @music ? matches.first(1) : matches
    end
    return [:other] if groups.empty? && names.any?

    groups.uniq
  end
end
