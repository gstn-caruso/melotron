require Rails.root.join("lib/melotron_codex_saga/section_protocol")

class CatalogSectionInventory
  Contract = MelotronCodexSaga::SectionProtocol
  attr_reader :data

  def initialize(source_key:, surface:, locale:, period:)
    @source_key = source_key
    @surface = surface
    @locale = locale
    @period = period
    @data = I18n.with_locale(locale) do
      { "surface" => surface, "period" => period.iso8601, "shelves" => shelves.shelves.first(Contract::MAX_SHELVES).filter_map { |shelf| inventory_shelf(shelf) } }
    end
  end

  def signature
    Digest::SHA256.hexdigest([Contract::VERSION, Contract::MODEL, Contract::SCHEMA, @locale, data].to_json)
  end

  def empty? = data.fetch("shelves").empty?

  private

  def shelves
    items = MediaItem.in_source_key(@source_key)
    collections = MediaCollection.in_source_key(@source_key)
    if @surface == "home"
      catalog = if HomeTheme.enabled?
        HomeThemeCatalog.new(items: items, collections: collections, source_key: @source_key)
      else
        HomeCatalog.new(items: items, collections: collections, source_key: @source_key)
      end
      return CatalogSectionShelves.home(catalog: catalog)
    end

    folders = LibraryIndex.folders_for_key(@source_key)
    scope = CatalogSectionShelves.scope_for(@surface, folders: folders)
    return CatalogSectionShelves.new([]) unless scope

    tab, folder = scope
    filter = CatalogBrowseFilter.new(tab: tab, folder: folder, folders: folders, query: nil, category: nil, order: nil, view: nil)
    catalog = CatalogBrowse.new(filter, items: items, collections: collections, activities: MediaActivity.none)
    if filter.concerts?
      concerts = catalog.concerts
      return CatalogSectionShelves.concerts(sections: concerts.sections(filter.concert_view, facets: catalog.concert_facets(concerts)))
    end
    CatalogSectionShelves.browse(listing: catalog.listing, filter: filter)
  end

  def inventory_shelf(shelf)
    entries = shelf.entries.lazy.filter_map do |entry|
      ref = CatalogSectionShelves.reference(entry)
      next unless ref
      work = entry.is_a?(CatalogSagaProjection::Card) ? entry.saga : entry
      title = bounded(work.respond_to?(:display_title) ? work.display_title : work.title)
      next if title.blank?
      year = work.display_year if work.respond_to?(:display_year)
      { "ref" => ref, "title" => title, "year" => (year if year.is_a?(Integer) && year.between?(1, 9999)) }
    end.uniq { |entry| entry.fetch("ref") }.first(Contract::MAX_CANDIDATES)
    title = bounded(shelf.title)
    return if entries.empty? || title.blank?

    { "key" => shelf.key, "title" => title, "entries" => entries }
  end

  def bounded(value)
    value.to_s.scrub.delete("<>").gsub(/[\p{Cc}]/, " ").squish.byteslice(0, 80).scrub("").strip
  end
end
