class CatalogGenres
  def initialize(items:, collections: MediaCollection.none, music: false)
    groups = CatalogGenreGroups.new(music: music)
    @item_ids = Hash.new { |hash, key| hash[key] = Set.new }
    @member_item_ids = Hash.new { |hash, key| hash[key] = Set.new }
    @collection_ids = Hash.new { |hash, key| hash[key] = Set.new }

    items = items.with_catalog_metadata_identities
    collections = collections.with_catalog_metadata_identities
    collection_ids = Set.new
    manually_classified = Set.new
    collections.find_each do |entry|
      collection_ids << entry.id
      manually_classified << entry.id if entry.manual_genres?
      keys = groups.keys(entry.catalog_genres)
      keys << :anime if !music && CatalogClassification.anime?(entry)
      keys.uniq.each { |key| @collection_ids[key] << entry.id }
    end
    items.find_each do |entry|
      parent_id = entry.media_collection_id
      next if manually_classified.include?(parent_id)

      keys = groups.keys(entry.catalog_genres)
      keys << :anime if !music && CatalogClassification.anime?(entry)
      keys.uniq.each do |key|
        @member_item_ids[key] << entry.id
        @item_ids[key] << entry.id unless collection_ids.include?(parent_id)
        @collection_ids[key] << parent_id if collection_ids.include?(parent_id)
      end
    end
    @collection_ids.each do |key, ids|
      @collection_ids[:other].subtract(ids) if key != :other && @collection_ids.key?(:other)
    end

    keys = (@item_ids.keys | @collection_ids.keys).reject do |key|
      @item_ids.fetch(key, []).empty? && @collection_ids.fetch(key, []).empty?
    end
    @labels = keys.to_h { |key| [key, I18n.t("catalog.genre_groups.#{key}")] }
  end

  def choices
    @labels.sort_by { |key, label| [key == :other ? 1 : 0, MediaText.normalize(label)] }.map(&:last)
  end

  # Reuse the same membership that powers genre filtering; do not rescan titles.
  def shelves(entries)
    choices.filter_map do |label|
      key = @labels.key(label)
      movies = @item_ids.fetch(key, Set.new)
      collections = @collection_ids.fetch(key, Set.new)
      matching = entries.select { |entry| (entry.is_a?(MediaCollection) ? collections : movies).include?(entry.id) }
      [label, matching] if matching.any?
    end
  end

  # The ordinary catalogue groups episodes by series. For a saga, the
  # actual episode can itself qualify under the same effective taxonomy.
  def include?(entry, genre)
    ids = entry.is_a?(MediaCollection) ? @collection_ids : @member_item_ids
    ids.fetch(@labels.key(genre), Set.new).include?(entry.id)
  end

  def filter(scope, genre)
    ids = scope.model == MediaCollection ? @collection_ids : @item_ids
    scope.where(id: ids.fetch(@labels.key(genre), []).to_a)
  end
end
