require "digest"

class HomeCatalog
  SHELF_SIZE = 12
  DESIGN_CANDIDATE_LIMIT = 24
  ALL_KEY = "todo".freeze
  Category = Data.define(:key, :title, :entries) do
    def more_entries?
      entries.size > HomeCatalog::SHELF_SIZE
    end
  end

  Preview = Data.define(:key, :title, :preview_entries, :more_entries) do
    def more_entries?
      more_entries
    end
  end

  Reference = Data.define(:kind, :id)
  Shelf = Data.define(:key, :title, :references)

  def self.folder_key(name)
    slug = name.parameterize.presence || "origen"
    "carpeta-#{slug}-#{Digest::SHA256.hexdigest(name).first(12)}"
  end

  def initialize(items:, collections:, source_key: nil, hidden_movie_ids: Set.new)
    @items = items
    @collections = collections
    @source_key = source_key
    @hidden_movie_ids = hidden_movie_ids
  end

  def featured
    @items.where(kind: "movie").order(Arel.sql("artwork_path IS NULL"), file_modified_at: :desc, id: :asc).first ||
      @collections.where(kind: "series").order(Arel.sql("artwork_path IS NULL")).order_display_title.first ||
      @items.where(kind: %w[episode video]).order(file_modified_at: :desc, id: :asc).first ||
      @collections.where(kind: "album").order(Arel.sql("artwork_path IS NULL")).order_display_title.first ||
      @items.where(kind: "track").order_display_title.first
  end

  def saga_cards
    return [] unless @source_key

    saga_projection.cards
  end

  def editorial_previews(limit: SHELF_SIZE, pinned: [])
    raise ArgumentError, "invalid preview limit" unless (SHELF_SIZE..DESIGN_CANDIDATE_LIMIT).cover?(limit)
    shelves = editorial_shelves(limit: limit + 1, pinned: pinned.to_set)
    visible = shelves.flat_map { |shelf| shelf.references.first(limit) }
    records = load_records(visible)

    shelves.map { |shelf| preview(shelf, records, limit) }
  end

  def category(key)
    return unless key.is_a?(String)

    if key == ALL_KEY
      entries = @items.includes(:media_collection).to_a + @collections.to_a
      return Category.new(key: ALL_KEY, title: I18n.t("home.all_catalog"), entries: alphabetically(entries))
    end

    shelf = if key.start_with?("carpeta-")
      name = folder_names.find { |folder| self.class.folder_key(folder) == key }
      folder_shelves(name: name).first if name
    else
      editorial_shelves(target: key).first
    end
    return unless shelf

    records = load_records(shelf.references)
    Category.new(key: shelf.key, title: shelf.title, entries: shelf.references.filter_map { |reference| records[reference] })
  end

  private

  def saga_projection
    @saga_projection ||= CatalogSagaProjection.new(source_key: @source_key,
      items: @items.where(kind: %w[movie episode video]), collections: @collections.where(kind: "series"), hidden_movie_ids: @hidden_movie_ids)
  end

  def preview(shelf, records, limit)
    entries = shelf.references.first(limit).filter_map { |reference| records[reference] }
    Preview.new(key: shelf.key, title: shelf.title, preview_entries: entries, more_entries: shelf.references.size > limit)
  end

  def load_records(references)
    items, collections = references.uniq.partition { |reference| reference.kind == :item }
    records = {}
    @items.where(id: items.map(&:id)).includes(:media_collection).with_catalog_metadata_identities.each { |item| records[Reference.new(:item, item.id)] = item }
    @collections.where(id: collections.map(&:id)).with_catalog_metadata_identities.each { |collection| records[Reference.new(:collection, collection.id)] = collection }
    records
  end

  def folder_names
    (@collections.distinct.pluck(:category) + standalone_items.distinct.pluck(:category)).uniq
  end

  def folder_shelves(name:)
    collections = @collections.where(category: name)
    items = standalone_items.where(category: name)
    rows = collections.pluck(:id, CatalogGroup.display_title_expression, :kind, :category).map { |row| [:collection, *row] } +
      items.pluck(:id, MediaItem.display_title_expression, :kind, :category).map { |row| [:item, *row] }

    groups = Hash.new { |categories, key| categories[key] = [] }
    rows.sort_by { |_, id, title, kind, category| [MediaText.normalize(category), category, MediaText.normalize(title), kind, id] }
      .each do |type, id, _title, _kind, category|
        add_to_categories(groups, Reference.new(type, id), [category], limit: nil)
      end

    groups.map { |folder, references| Shelf.new(self.class.folder_key(folder), folder, references) }
  end

  def editorial_shelves(limit: nil, target: nil, items: @items, collections: @collections, pinned: Set.new)
    groups = Hash.new { |categories, key| categories[key] = [] }
    HomeEditorialEntries.for(items.where(kind: "movie").order(file_modified_at: :desc, id: :asc)).each do |entry|
      reference = Reference.new(:item, entry.id)
      if entry.argentine?
        add_to_categories(groups, reference, [:argentine_cinema], limit: nil, target: target) unless pinned.include?(reference)
        # The special shelf owns its Home preview. Genre destinations retain
        # the film in their full catalogue, rather than mutating its genres.
        next unless target && target != ArgentineCinema::KEY
      end
      keys = entry.genre_keys
      keys << :anime if CatalogClassification.anime_folder?(entry.category) || GenreVocabulary.names(entry.genres).include?("anime")
      keys << (entry.year < 1980 ? :classics : entry.year - entry.year % 10) if entry.year
      add_to_categories(groups, reference, keys.presence || [:movies], limit: limit, target: target)
    end

    series = collections.where(kind: "series").order_display_title
    episode_genres = HomeEditorialEntries.for(@items.where(kind: "episode", media_collection_id: series.reorder(nil).select(:id)))
      .group_by(&:parent_id)
    HomeEditorialEntries.for(series).each do |entry|
      genres = episode_genres.fetch(entry.id, []).flat_map(&:genres)
      keys = [:series, *entry.genre_keys(genres)]
      keys << :anime if CatalogClassification.anime_folder?(entry.category) || GenreVocabulary.names(entry.genres + genres).include?("anime")
      add_to_categories(groups, Reference.new(:collection, entry.id), keys, limit: limit, target: target)
    end
    HomeEditorialEntries.for(standalone_items(items: items).where(kind: "episode").order(:title, :id)).each do |entry|
      keys = [:series, *entry.genre_keys]
      keys << :anime if CatalogClassification.anime_folder?(entry.category) || GenreVocabulary.names(entry.genres).include?("anime")
      add_to_categories(groups, Reference.new(:item, entry.id), keys, limit: limit, target: target)
    end

    HomeEditorialEntries.for(items.where(kind: "video").order(file_modified_at: :desc, id: :asc)).each do |entry|
      keys = entry.genre_keys
      category = MediaText.normalize(entry.category)
      keys << :live_music if category == "recitales"
      keys << :talks if category == "charlas"
      keys << :documentary if category == "documentales"
      add_to_categories(groups, Reference.new(:item, entry.id), keys, limit: limit, target: target)
    end

    albums = collections.where(kind: "album").where(CatalogGroup.display_year_expression.lt(1980)).order_display_year.order_display_title
    albums = albums.limit(limit) if limit
    albums.ids.each do |id|
      add_to_categories(groups, Reference.new(:collection, id), [:vintage_albums], limit: limit, target: target)
    end

    if groups.key?(:argentine_cinema)
      ranked = ArgentineCinema.rank(items, groups.fetch(:argentine_cinema))
      groups[:argentine_cinema] = limit ? ranked.first(limit) : ranked
    end
    decades = groups.keys.grep(Integer).sort.reverse
    order = [:argentine_cinema, :live_music, :vintage_albums, :talks, :series, :anime,
      *GenreVocabulary::SCREEN.keys, :classics, *decades, :movies]
    order.filter_map do |key|
      next unless groups.key?(key)

      Shelf.new(key, category_title(key), groups.fetch(key))
    end
  end

  def standalone_items(items: @items)
    grouped_items = items.where(kind: %w[episode track], media_collection_id: @collections.select(:id))
    items.where.not(id: grouped_items.select(:id))
  end

  def alphabetically(entries)
    entries.sort_by { |entry| [MediaText.normalize(entry.display_title), entry.kind, entry.id] }
  end

  def add_to_categories(groups, reference, keys, limit:, target: nil)
    keys.uniq.each do |key|
      next if target && key.to_s != target

      entries = groups[key]
      entries << reference if !limit || entries.size < limit
    end
  end

  def category_title(key)
    if key.is_a?(Integer)
      I18n.t("home.categories.decade", first_year: key, last_year: key + 9)
    else
      I18n.t("home.categories.#{key}")
    end
  end
end
