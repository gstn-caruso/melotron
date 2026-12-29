class CatalogBrowse
  Listing = Data.define(:sections, :categories, :category, :genre_filter, :scores, :music_plays, :audio_formats, :genre_shelves, :facets, :sagas)

  attr_reader :items, :collections

  def initialize(filter, items:, collections:, activities:, source_key: nil, hidden_movie_ids: Set.new)
    @filter = filter
    @items = filter.folder ? items.where(category: filter.folder).where("instr(relative_path, '/') > 0") : items
    @collections = filter.folder ? collections.where(category: filter.folder) : collections
    @activities = activities
    @hidden_movie_ids = hidden_movie_ids
    @sagas = saga_projection(source_key) if source_key && filter.saga_surface?
  end

  def listing
    genres = browse_genres unless @filter.searching?
    categories = genres ? genres.choices : folder_choices
    category = @filter.category
    if genres && category
      category = categories.find { |genre| MediaText.normalize(genre) == MediaText.normalize(category) }
    end

    facets = browse_facets unless @filter.searching?
    if @filter.music?
      music = MusicCatalog.new(items: items, collections: collections, activities: @activities,
        genres: genres, genre: category, facets: facets).listing(@filter.music_view)
      sections = music.sections
      music_plays = music.played_at
    else
      sections = title_sections(genres, category, facets)
      saga_cards = @sagas&.matching_cards(facets: facets, category: category, genres: genres) || []
      if CatalogScores::ORDERS.include?(@filter.sort)
        scores = CatalogScores.for((sections.flat_map(&:second) + saga_cards.flat_map(&:matching_entries)).uniq, @filter.sort)
        sections = sort_by_score(sections, scores)
      end
      if @sagas
        sections = @sagas.without_grouped(sections, saga_cards)
        saga_cards = @sagas.order(saga_cards, sort: @filter.sort, scores: scores)
      end
    end
    entries = sections.flat_map(&:second)
    audio_formats = AudioFormats.for_entries(entries, items: items)
    genre_shelves = @filter.cinema_landing? && genres ? genres.shelves(entries) : []
    Listing.new(sections: sections, categories: categories, category: category,
      genre_filter: genres.present?, scores: scores, music_plays: music_plays, audio_formats: audio_formats,
      genre_shelves: genre_shelves, facets: facets, sagas: saga_cards || [])
  end

  def concerts
    category = @filter.concert_category
    ConcertCatalog.new(items: category ? items.where(category: category) : items)
  end

  def concert_facets(catalog)
    recordings = catalog.concerts.flat_map { |concert| concert.recordings.map(&:video) }
    ActiveRecord::Associations::Preloader.new(records: recordings,
      associations: MediaItem.catalog_metadata_identity_associations).call
    CatalogFacets.new(entries: catalog.concerts, requested: @filter.advanced, music: true)
  end

  private

  def saga_projection(source_key)
    kinds = case @filter.tab
    when "movies" then @filter.folder ? %w[movie video] : %w[movie]
    when "series" then @filter.folder ? %w[episode video] : %w[episode]
    when "videos" then %w[video]
    else %w[movie episode video]
    end
    series = @filter.tab.in?([nil, "series"]) ? collections.where(kind: "series") : collections.none
    CatalogSagaProjection.new(source_key: source_key, items: items.where(kind: kinds), collections: series, hidden_movie_ids: @hidden_movie_ids)
  end

  def browse_facets
    scopes = if @filter.music?
      [collections.where(kind: "album"), items.where(kind: "track", media_collection_id: nil)]
    else
      section_scopes.map(&:last)
    end
    entries = Enumerator.new do |enumerator|
      seen = Set.new if @sagas
      scopes.each do |scope|
        scope.with_catalog_metadata_identities.find_each do |entry|
          enumerator << entry
          seen&.add(entry)
        end
      end
      @sagas&.entries&.each { |entry| enumerator << entry unless seen.include?(entry) }
    end
    CatalogFacets.new(entries: entries, requested: @filter.advanced, music: @filter.music?)
  end

  def title_sections(genres, category, facets)
    return CatalogSearch.new(@filter, items: items, collections: collections).sections if @filter.searching?

    section_scopes.map do |label, scope|
      scope = genres ? genres.filter(scope, category) : scope.where(category: category) if category
      scope = facets.filter(scope) if facets
      scope = scope.order_display_year if @filter.sort == "year"
      [I18n.t(label), scope.with_catalog_metadata_identities.order_display_title.to_a]
    end
  end

  def sort_by_score(sections, scores)
    sections.map do |label, entries|
      ordered = entries.sort_by.with_index do |entry, index|
        score = scores[entry]
        [score ? -score : Float::INFINITY, index]
      end
      [label, ordered]
    end
  end

  def browse_genres
    case @filter.tab
    when "movies"
      CatalogGenres.new(items: items.where(kind: "movie"))
    when "series"
      CatalogGenres.new(items: items.where(kind: "episode"), collections: collections.where(kind: "series"))
    when "music"
      CatalogGenres.new(items: items.where(kind: "track"), collections: collections.where(kind: "album"), music: true)
    end
  end

  def folder_choices
    return [] unless @filter.tab == "videos"

    items.where(kind: "video").distinct.order(:category).pluck(:category)
  end

  def section_scopes
    case @filter.tab
    when "movies"
      sections = [["ui.movies", items.where(kind: "movie")]]
      sections << ["ui.videos", items.where(kind: "video")] if @filter.folder
      sections
    when "series"
      sections = [["ui.series", collections.where(kind: "series")],
        ["catalog.loose_episodes", items.where(kind: "episode", media_collection_id: nil)]]
      sections << ["ui.videos", items.where(kind: "video")] if @filter.folder
      sections
    when "videos" then [["ui.videos", items.where(kind: "video")]]
    else
      [["ui.movies", items.where(kind: "movie")], ["ui.series", collections.where(kind: "series")],
        ["catalog.loose_episodes", items.where(kind: "episode", media_collection_id: nil)],
        ["catalog.albums", collections.where(kind: "album")],
        ["catalog.loose_tracks", items.where(kind: "track", media_collection_id: nil)],
        ["ui.videos", items.where(kind: "video")]]
    end
  end
end
