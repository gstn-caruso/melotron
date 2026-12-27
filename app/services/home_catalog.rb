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

  Previews = Data.define(:editorial, :folders)
  Reference = Data.define(:kind, :id)
  Shelf = Data.define(:key, :title, :references)

  def self.folder_key(name)
    slug = name.parameterize.presence || "origen"
    "carpeta-#{slug}-#{Digest::SHA256.hexdigest(name).first(12)}"
  end

  def initialize(items:, collections:)
    @items = items
    @collections = collections
  end

  def featured
    @items.where(kind: "movie").order(Arel.sql("artwork_path IS NULL"), file_modified_at: :desc, id: :asc).first ||
      @collections.where(kind: "series").order(Arel.sql("artwork_path IS NULL"), :title, :id).first ||
      @items.where(kind: %w[episode video]).order(file_modified_at: :desc, id: :asc).first ||
      @collections.where(kind: "album").order(Arel.sql("artwork_path IS NULL"), :title, :id).first ||
      @items.where(kind: "track").order(:title, :id).first
  end

  def previews
    editorial = editorial_shelves(limit: SHELF_SIZE + 1)
    folders = folder_shelves(limit: SHELF_SIZE + 1)
    visible = (editorial + folders).flat_map { |shelf| shelf.references.first(SHELF_SIZE) }
    records = load_records(visible)

    Previews.new(editorial: editorial.map { |shelf| preview(shelf, records) },
      folders: folders.map { |shelf| preview(shelf, records) })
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

  def folder_shelves(limit: nil, name: nil)
    collections = name ? @collections.where(category: name) : @collections
    items = name ? standalone_items.where(category: name) : standalone_items
    rows = collections.pluck(:id, :title, :kind, :category).map { |row| [:collection, *row] } +
      items.pluck(:id, :title, :kind, :category).map { |row| [:item, *row] }

    groups = Hash.new { |categories, key| categories[key] = [] }
    rows.sort_by { |_, id, title, kind, category| [MediaText.normalize(category), category, MediaText.normalize(title), kind, id] }
      .each do |type, id, _title, _kind, category|
        add_to_categories(groups, Reference.new(type, id), [category], limit: limit)
      end

    groups.map { |folder, references| Shelf.new(self.class.folder_key(folder), folder, references) }
  end

  def editorial_shelves(limit: nil, target: nil)
    groups = Hash.new { |categories, key| categories[key] = [] }
    @items.where(kind: "movie").order(file_modified_at: :desc, id: :asc).pluck(:id, :genres, :category, :year).each do |id, genres, category, year|
      keys = GenreVocabulary.editorial_keys(genres)
      keys << :argentine_cinema if MediaText.normalize(category) == "cine argentino"
      keys << (year < 1980 ? :classics : year - year % 10) if year
      add_to_categories(groups, Reference.new(:item, id), keys.presence || [:movies], limit: limit, target: target)
    end

    episode_genres = @items.where(kind: "episode").where.not(media_collection_id: nil)
      .distinct.pluck(:media_collection_id, :genres)
      .group_by(&:first)
    @collections.where(kind: "series").order(:title, :id).pluck(:id, :category).each do |id, category|
      genres = episode_genres.fetch(id, []).flat_map(&:last)
      keys = [series_key(category), *GenreVocabulary.editorial_keys(genres)]
      add_to_categories(groups, Reference.new(:collection, id), keys, limit: limit, target: target)
    end
    standalone_items.where(kind: "episode").order(:title, :id).pluck(:id, :category, :genres).each do |id, category, genres|
      keys = [series_key(category), *GenreVocabulary.editorial_keys(genres)]
      add_to_categories(groups, Reference.new(:item, id), keys, limit: limit, target: target)
    end

    @items.where(kind: "video").order(file_modified_at: :desc, id: :asc).pluck(:id, :genres, :category).each do |id, genres, category|
      keys = GenreVocabulary.editorial_keys(genres)
      keys << :live_music if MediaText.normalize(category) == "recitales"
      keys << :talks if MediaText.normalize(category) == "charlas"
      keys << :documentary if MediaText.normalize(category) == "documentales"
      add_to_categories(groups, Reference.new(:item, id), keys, limit: limit, target: target)
    end

    albums = @collections.where(kind: "album", year: ...1980).order(year: :desc, title: :asc, id: :asc)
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

  def standalone_items
    grouped_items = @items.where(kind: %w[episode track], media_collection_id: @collections.select(:id))
    @items.where.not(id: grouped_items.select(:id))
  end

  def alphabetically(entries)
    entries.sort_by { |entry| [MediaText.normalize(entry.title), entry.kind, entry.id] }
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
