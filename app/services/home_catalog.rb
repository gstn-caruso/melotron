require "digest"

class HomeCatalog
  SHELF_SIZE = 12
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

  def initialize(items:, collections:, source_key: nil)
    @items = items
    @collections = collections
    @source_key = source_key
  end

  def featured
    @items.where(kind: "movie").order(Arel.sql("artwork_path IS NULL"), file_modified_at: :desc, id: :asc).first ||
      @collections.where(kind: "series").order(Arel.sql("artwork_path IS NULL")).order_display_title.first ||
      @items.where(kind: %w[episode video]).order(file_modified_at: :desc, id: :asc).first ||
      @collections.where(kind: "album").order(Arel.sql("artwork_path IS NULL")).order_display_title.first ||
      @items.where(kind: "track").order_display_title.first
  end

  def saga_cards(entries: nil)
    return [] unless @source_key

    projection = saga_projection
    projection.order(projection.matching_cards(entries: entries))
  end

  def without_grouped(entries, cards)
    return entries if cards.empty?

    grouped = saga_projection.grouped_entries(cards)
    entries.reject { |entry| grouped.include?(entry) }
  end

  def editorial_previews
    grouped = @source_key ? saga_projection.grouped_entries(saga_cards) : Set.new
    items, collections = grouped.partition { |entry| entry.is_a?(MediaItem) }
    shelves = editorial_shelves(limit: SHELF_SIZE + 1, items: @items.where.not(id: items.map(&:id)),
      collections: @collections.where.not(id: collections.map(&:id)))
    visible = shelves.flat_map { |shelf| shelf.references.first(SHELF_SIZE) }
    records = load_records(visible)

    shelves.map { |shelf| preview(shelf, records) }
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
      items: @items.where(kind: %w[movie episode video]), collections: @collections.where(kind: "series"), preload_metadata: false)
  end

  def preview(shelf, records)
    entries = shelf.references.first(SHELF_SIZE).filter_map { |reference| records[reference] }
    Preview.new(key: shelf.key, title: shelf.title, preview_entries: entries, more_entries: shelf.references.size > SHELF_SIZE)
  end

  def load_records(references)
    items, collections = references.uniq.partition { |reference| reference.kind == :item }
    records = {}
    @items.where(id: items.map(&:id)).includes(:media_collection).each { |item| records[Reference.new(:item, item.id)] = item }
    @collections.where(id: collections.map(&:id)).each { |collection| records[Reference.new(:collection, collection.id)] = collection }
    records
  end

  def folder_names
    (@collections.distinct.pluck(:category) + standalone_items.distinct.pluck(:category)).uniq
  end

  def folder_shelves(name:)
    collections = @collections.where(category: name)
    items = standalone_items.where(category: name)
    rows = collections.pluck(:id, MediaCollection.display_title_expression, :kind, :category).map { |row| [:collection, *row] } +
      items.pluck(:id, MediaItem.display_title_expression, :kind, :category).map { |row| [:item, *row] }

    groups = Hash.new { |categories, key| categories[key] = [] }
    rows.sort_by { |_, id, title, kind, category| [MediaText.normalize(category), category, MediaText.normalize(title), kind, id] }
      .each do |type, id, _title, _kind, category|
        add_to_categories(groups, Reference.new(type, id), [category], limit: nil)
      end

    groups.map { |folder, references| Shelf.new(self.class.folder_key(folder), folder, references) }
  end

  def editorial_shelves(limit: nil, target: nil, items: @items, collections: @collections)
    groups = Hash.new { |categories, key| categories[key] = [] }
    items.where(kind: "movie").order(file_modified_at: :desc, id: :asc).pluck(:id, :genres, :category, MediaItem.display_year_expression, :manual_metadata).each do |id, genres, category, year, manual|
      genres = manual.fetch("genres", genres)
      keys = GenreVocabulary.editorial_keys(genres)
      argentine = manual.key?("countries") ? manual.fetch("countries").any? { |country| MediaText.normalize(country) == "argentina" } : MediaText.normalize(category) == "cine argentino"
      keys << :argentine_cinema if argentine
      keys << (year < 1980 ? :classics : year - year % 10) if year
      add_to_categories(groups, Reference.new(:item, id), keys.presence || [:movies], limit: limit, target: target)
    end

    episode_genres = @items.where(kind: "episode").where.not(media_collection_id: nil)
      .distinct.pluck(:media_collection_id, :genres)
      .group_by(&:first)
    collections.where(kind: "series").order_display_title.pluck(:id, :category, :manual_metadata).each do |id, category, manual|
      genres = manual.fetch("genres") { episode_genres.fetch(id, []).flat_map(&:last) }
      keys = [series_key(category), *GenreVocabulary.editorial_keys(genres)]
      add_to_categories(groups, Reference.new(:collection, id), keys, limit: limit, target: target)
    end
    standalone_items(items: items).where(kind: "episode").order(:title, :id).pluck(:id, :category, :genres).each do |id, category, genres|
      keys = [series_key(category), *GenreVocabulary.editorial_keys(genres)]
      add_to_categories(groups, Reference.new(:item, id), keys, limit: limit, target: target)
    end

    items.where(kind: "video").order(file_modified_at: :desc, id: :asc).pluck(:id, :genres, :category).each do |id, genres, category|
      keys = GenreVocabulary.editorial_keys(genres)
      keys << :live_music if MediaText.normalize(category) == "recitales"
      keys << :talks if MediaText.normalize(category) == "charlas"
      keys << :documentary if MediaText.normalize(category) == "documentales"
      add_to_categories(groups, Reference.new(:item, id), keys, limit: limit, target: target)
    end

    albums = collections.where(kind: "album").where(MediaCollection.display_year_expression.lt(1980)).order_display_year.order_display_title
    albums = albums.limit(limit) if limit
    albums.ids.each do |id|
      add_to_categories(groups, Reference.new(:collection, id), [:vintage_albums], limit: limit, target: target)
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

  def series_key(category)
    %w[anime animes].include?(MediaText.normalize(category)) ? :anime : :series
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
