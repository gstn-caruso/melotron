# A category is one primary human conflict or a documentary's central subject.
# Only works (not chapters, music or concert files) enter thematic shelves.
class HomeThemeCatalog
  DOCUMENTARY_CATEGORIES = %w[documental documentales].freeze

  def self.works(items)
    items.where(kind: "movie").or(items.where(kind: "video").where("lower(category) IN (?)", DOCUMENTARY_CATEGORIES))
  end

  def self.playable(items)
    works(items).or(items.where(kind: "episode"))
  end

  def self.continuable?(entry)
    !HomeTheme.excluded?(entry.catalog_identity, entry.home_theme) &&
      !(entry.media_collection && HomeTheme.excluded?(entry.media_collection.catalog_identity, entry.media_collection.home_theme))
  end

  def self.reference_for(entry)
    if entry.kind == "episode" && entry.media_collection&.kind == "series" && entry.media_collection.available?
      HomeCatalog::Reference.new(:collection, entry.media_collection_id)
    else
      HomeCatalog::Reference.new(:item, entry.id)
    end
  end

  def initialize(items:, collections:, pinned: [], source_key: nil, hidden_ids: Set.new)
    @items = self.class.works(items)
    @collections = collections.where(kind: "series")
    @pinned = pinned.to_set
    @source_key = source_key
    @hidden_ids = hidden_ids
  end

  def present?
    groups.values.any?(&:any?)
  end

  def saga_cards
    return [] unless @source_key

    visible_refs = groups.values.flatten
    item_ids, collection_ids = visible_refs.partition { |ref| ref.kind == :item }
    @saga_cards ||= CatalogSagaProjection.new(source_key: @source_key,
      items: @items.where(id: item_ids.map(&:id)), collections: @collections.where(id: collection_ids.map(&:id)),
      hidden_movie_ids: @hidden_ids).cards
  end

  def editorial_previews(limit: HomeCatalog::SHELF_SIZE)
    raise ArgumentError, "invalid preview limit" unless (HomeCatalog::SHELF_SIZE..HomeCatalog::DESIGN_CANDIDATE_LIMIT).cover?(limit)

    refs = groups(exclude: @pinned)
    refs[ArgentineCinema::KEY] = ArgentineCinema.rank(@items, refs.fetch(ArgentineCinema::KEY))
    records = load_records(refs.values.flat_map { |entries| entries.first(limit) })
    refs.filter_map do |key, entries|
      next if entries.empty?

      HomeCatalog::Preview.new(key: key, title: title(key),
        preview_entries: entries.first(limit).filter_map { |ref| records[ref] }, more_entries: entries.size > limit)
    end
  end

  def category(key)
    return unless key.is_a?(String)

    refs = groups
    entries = key == HomeCatalog::ALL_KEY ? refs.values.flatten : refs[key]
    return unless entries
    entries = ArgentineCinema.rank(@items, entries) if key == ArgentineCinema::KEY

    records = load_records(entries)
    heading = key == HomeCatalog::ALL_KEY ? I18n.t("home.all_catalog") : title(key)
    HomeCatalog::Category.new(key: key, title: heading, entries: entries.filter_map { |ref| records[ref] })
  end

  private

  def groups(exclude: Set.new)
    buckets = [ArgentineCinema::KEY, *HomeTheme::KEYS].index_with { [] }
    [[@items, :item], [@collections, :collection]].each do |scope, type|
      model = scope.model
      scope.order(model.display_title_expression, :id).pluck(:id, :kind, :title, :original_title, :artist,
        :year, :imdb_id, :home_theme).each do |id, *identity, theme|
        reference = HomeCatalog::Reference.new(type, id)
        next if exclude.include?(reference) || HomeTheme.excluded?(identity, theme)

        key = type == :item && argentine_ids.include?(id) ? ArgentineCinema::KEY : HomeTheme.key(identity, theme)
        buckets.fetch(key) << reference
      end
    end
    buckets
  end

  # Same source/profile-scoped catalogue represents one request. present?,
  # saga_cards and editorial_previews share this classification projection.
  def argentine_ids
    @argentine_ids ||= ArgentineCinema.ids(@items).to_set
  end

  def title(key) = I18n.t(key == ArgentineCinema::KEY ? "home.categories.argentine_cinema" : "home.themes.#{key}")

  def load_records(references)
    items, collections = references.partition { |reference| reference.kind == :item }
    records = {}
    @items.where(id: items.map(&:id)).includes(:media_collection, :file_metadata).with_catalog_metadata_identities.each do |entry|
      records[HomeCatalog::Reference.new(:item, entry.id)] = entry
    end
    @collections.where(id: collections.map(&:id)).with_catalog_metadata_identities.each do |entry|
      records[HomeCatalog::Reference.new(:collection, entry.id)] = entry
    end
    records
  end
end
