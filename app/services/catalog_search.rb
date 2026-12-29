class CatalogSearch
  def initialize(filter, items:, collections:)
    @filter = filter
    @items = items
    @collections = collections
    @query = MediaText.normalize(filter.query)
  end

  def sections
    return [] if @query.blank?

    items = matching(@items.where(kind: item_kinds).with_catalog_metadata_identities)
    collections = matching(@collections.where(kind: collection_kinds).with_catalog_metadata_identities)
    recordings, videos = items.select { |item| item.kind == "video" }.partition { |item| ConcertCatalog.category?(item.category) }
    recordings = [] if @filter.tab == "videos"
    videos = [] if @filter.tab == "concerts"
    [
      ["ui.movies", items.select { |item| item.kind == "movie" }],
      ["ui.series", collections.select { |entry| entry.kind == "series" }],
      ["catalog.albums", collections.select { |entry| entry.kind == "album" }],
      ["catalog.episodes", items.select { |item| item.kind == "episode" }],
      ["catalog.tracks", items.select { |item| item.kind == "track" }],
      ["ui.concerts", recordings],
      ["ui.videos", videos]
    ].map { |label, entries| [I18n.t(label), entries] }
  end

  private

  def item_kinds
    case @filter.tab
    when "movies" then %w[movie]
    when "series" then %w[episode]
    when "music" then %w[track]
    when "concerts", "videos" then %w[video]
    else %w[movie episode track video]
    end
  end

  def collection_kinds
    case @filter.tab
    when "series" then %w[series]
    when "music" then %w[album]
    when "movies", "concerts", "videos" then []
    else %w[series album]
    end
  end

  def matching(scope)
    scope = scope.where(category: @filter.category) if @filter.category
    titles = scope.matching(@query)
    # The existing index covers filenames, titles, artists and other scan data.
    # Only additional credit-bearing rows need their persisted metadata inspected.
    credits = scope.where.not(id: titles.select(:id))
      .where(<<~SQL)
        json_type(nfo_metadata, '$.credits') = 'object' OR EXISTS (
          SELECT 1 FROM json_each(catalog_metadata, '$.sources') AS provider
          WHERE CASE WHEN provider.type = 'object' THEN json_type(provider.value, '$.credits') END = 'object'
        )
      SQL
      .find_each(batch_size: 100).select { |entry| credit_matches?(entry) }

    (titles.select { |entry| effective_index_match?(entry) } + credits).sort_by do |entry|
      [(@filter.sort == "year" ? -entry.display_year.to_i : 0), entry.display_title, entry.id]
    end
  end

  # The index also retains the original scan text. When a local correction
  # exists, validate matching against effective values so a replaced artist
  # or credit cannot still appear as the reason for a search hit.
  def effective_index_match?(entry)
    return true if entry.manual_metadata.empty? || entry.manual_search_text.include?(@query)

    collection_title = entry.media_collection&.display_title if entry.respond_to?(:media_collection)
    fields = [entry.display_title, entry.original_title, collection_title, entry.display_artist,
      entry.display_year, entry.category, *entry.catalog_genres]
    MediaText.normalize(fields.join(" ")).include?(@query) || credit_matches?(entry)
  end

  def credit_matches?(entry)
    entry.catalog_details.fetch(:credits).values.any? do |people|
      people.any? { |person| MediaText.normalize(person.fetch("name")).include?(@query) }
    end
  end
end
