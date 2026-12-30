# The logical catalogue is organized by media type. The explicit Anime folder
# remains a curator-supplied tag, not a distinct catalogue or a filesystem move.
class CatalogClassification
  ANIME = %w[anime animes].freeze
  CINEMA_FOLDERS = { "movies" => "peliculas", "series" => "series" }.freeze

  def self.anime_folder?(folder)
    ANIME.include?(MediaText.normalize(folder))
  end

  def self.anime?(entry)
    return true if anime_folder?(entry.category)

    GenreVocabulary.names(entry.catalog_genres + entry.catalog_topics.fetch(:tags)).any? { |name| name.in?(%w[anime animes]) || name == "japanese animation" }
  end

  def self.canonical_cinema_folder?(tab, folder)
    CINEMA_FOLDERS[tab] && CINEMA_FOLDERS[tab] == MediaText.normalize(folder)
  end

  def self.tab_for(kind)
    case kind
    when "movie" then "movies"
    when "series", "episode" then "series"
    when "album", "track" then "music"
    end
  end
end
