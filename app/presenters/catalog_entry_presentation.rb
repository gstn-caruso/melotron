class CatalogEntryPresentation
  ICONS = { "movie" => :film, "episode" => :tv, "series" => :tv, "album" => :music, "track" => :music }.freeze

  attr_reader :entry

  def self.for(entry, routes:, favorites:)
    type = case entry
    when MediaItem then Item
    when MediaCollection then Collection
    when ConcertCatalog::Concert then Concert
    else raise ArgumentError, "Unsupported catalog entry: #{entry.class}"
    end
    type.new(entry, routes: routes, favorites: favorites)
  end

  def initialize(entry, routes:, favorites:)
    @entry = entry
    @routes = routes
    @favorites = favorites
  end

  def artwork_url(backdrop: false)
    image_path(**(backdrop ? { fondo: 1 } : {}))
  end

  # Cinematic hero never starts media extraction: display only an already cached image.
  def cinema_artwork
    item = entry.is_a?(MediaCollection) ? entry.representative : entry
    if item && MediaFiles.new(item).cached_backdrop
      ["backdrop", @routes.media_art_path(item, fondo: 1, cache: 1)]
    elsif CommercialPosters.path(entry)
      ["poster", poster_url]
    else
      ["text", nil]
    end
  end

  def poster_url
    image_path(poster: 1)
  end

  def icon
    ICONS.fetch(entry.kind, :videos)
  end

  def metadata
    [entry.category, entry.year].compact.join(" · ")
  end

  def poster_metadata
    genres = entry.catalog_genres.flat_map { |genre| genre.split(/[\/|;,]/) }
      .filter_map { |genre| genre.squish.presence }
      .uniq { |genre| MediaText.normalize(genre) }
    [entry.year, *genres.first(2)].compact.join(" · ")
  end

  def description
    { "text" => entry.description } if entry.description.present?
  end

  def movie? = false
  def music? = false
  def playable? = false
  def poster? = false
  def audio_album = nil

  def curated_partial = "catalog/card"
  def curated_focus_prefix(prefix) = prefix
  def activity(_progress) = nil

  class Item < CatalogEntryPresentation
    def url(**options) = @routes.media_item_path(entry, **options)
    def image_path(**options) = @routes.media_art_path(entry, **options)
    def favorite_path = @routes.favorite_media_path(entry)
    def favorite? = @favorites.item?(entry)
    def movie? = entry.kind == "movie"
    def music? = entry.audio?
    def playable? = true
    def poster? = movie?
    def audio_album = entry.media_collection
    def activity(progress) = progress&.[](entry.id)

    def metadata
      if music?
        [entry.artist.presence || entry.category, entry.year].compact.join(" · ")
      elsif entry.kind == "episode"
        episode = "T#{entry.season} · E#{entry.episode}" if entry.season && entry.episode
        [entry.media_collection&.title || entry.category, episode].compact.join(" · ")
      else
        super
      end
    end

    def description
      movie? ? entry.film_synopsis : super
    end
  end

  class Collection < CatalogEntryPresentation
    def url(**options) = @routes.media_collection_path(entry, **options)
    def image_path(**options) = @routes.collection_art_path(entry, **options)
    def favorite_path = @routes.favorite_collection_path(entry)
    def favorite? = @favorites.collection?(entry)
    def music? = entry.kind == "album"
    def poster? = entry.kind == "series"
    def audio_album = entry

    def metadata
      music? ? [entry.artist.presence || entry.category, entry.year].compact.join(" · ") : super
    end
  end

  class Concert < CatalogEntryPresentation
    def image_path(**options) = @routes.media_art_path(entry.artwork, **options)
    def favorite_path = @routes.favorite_concert_path(entry.identity)
    def favorite? = @favorites.concert?(entry)
    def icon = :videos
    def description = nil
    def curated_partial = "catalog/concert_card"
    def curated_focus_prefix(prefix) = "#{prefix}_concert"
    def artwork_entry = entry.artwork

    def group?
      entry.known_video_ids.many? || favorite?
    end

    def url(view: nil, category: nil, **options)
      if group?
        @routes.browse_path(tipo: "concerts", vista: view, categoria: category, recital: entry.identity, **options)
      else
        @routes.media_item_path(entry.first_video, **options)
      end
    end

    def metadata(view: nil)
      details = [view == "artist" ? entry.year : entry.artist]
      details << I18n.t("catalog.concert_recordings", count: entry.recordings.size) if group?
      details.compact.join(" · ")
    end

    def action_icon
      group? ? :right : :play
    end

    def card_favorite
      group? ? self : Item.new(entry.first_video, routes: @routes, favorites: @favorites)
    end
  end
end
