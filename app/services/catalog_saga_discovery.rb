# Infer membership only from exact indexed paths and explicit media roles.
# No filename-prefix similarity, NAS access or mutation of the indexed titles.
class CatalogSagaDiscovery
  SERIES_CATEGORIES = %w[anime animes series television tv].freeze
  MOVIE_FOLDERS = %w[peliculas movies films].freeze
  SAGA_FOLDERS = %w[sagas franquicias franchises].freeze
  OVA_FOLDERS = %w[ova ovas oad oads ona onas].freeze
  EXTRA_FOLDERS = %w[extra extras openings endings especiales specials].freeze
  BATCH_SIZE = 200

  def initialize(source_key)
    @source_key = source_key
  end

  def incorporate(paths)
    roots = paths.filter_map { |path| candidate_root(path) }
    existing_roots = CatalogSaga.in_source_key(@source_key).pluck(:root_path)
    roots |= existing_roots.select { |root| paths.any? { |path| path.start_with?("#{root}/") } }
    roots.uniq.each { |root| discover(root) }
  end

  def scan(limit: 20, after: nil)
    roots = MediaCollection.in_source_key(@source_key).where(kind: "series").pluck(:relative_path)
    MediaItem.in_source_key(@source_key).where(kind: "movie").find_each(batch_size: BATCH_SIZE) do |entry|
      root = candidate_root(entry.relative_path)
      roots << root if root
    end
    roots = roots.compact.uniq.sort
    roots = roots.drop_while { |root| root <= after } if after.present?
    page = roots.first(limit)
    page.each { |root| discover(root) }
    page.last if roots.size > page.size
  end

  # Explicit confirmation is the only path for generic movie directories
  # without an existing series or a franchise-labelled folder.
  def confirm_folder(root)
    raise ArgumentError, "Invalid catalog root" unless valid_root?(root) && !container_root?(root)
    saga = discover(root, confirmed: true)
    raise ArgumentError, "No supported works in this catalog root" unless saga&.qualified?

    saga
  end

  private

  def candidate_root(path)
    parts = path.split("/")
    return if parts.size < 3

    category = MediaText.normalize(parts.first)
    second = MediaText.normalize(parts[1])
    if SERIES_CATEGORIES.include?(category) && MOVIE_FOLDERS.include?(second) && parts.size >= 4
      return parts.first(3).join("/")
    end
    if SAGA_FOLDERS.include?(category)
      return parts.first(2).join("/")
    end
    if MOVIE_FOLDERS.include?(category) && SAGA_FOLDERS.include?(second) && parts.size >= 4
      return parts.first(3).join("/")
    end
    parts.first(2).join("/") if SERIES_CATEGORIES.include?(category) && !MOVIE_FOLDERS.include?(second)
  end

  def valid_root?(root)
    root.is_a?(String) && root.bytesize <= 1024 && root.split("/").size >= 2 &&
      root.split("/").none? { |part| part.blank? || part.in?(%w[. ..]) } && !root.start_with?("/")
  end

  def container_root?(root)
    parts = root.split("/").map { |part| MediaText.normalize(part) }
    parts.size == 2 && (MOVIE_FOLDERS.include?(parts.last) || SAGA_FOLDERS.include?(parts.last))
  end

  def discover(root, confirmed: false)
    return unless valid_root?(root)

    saga = CatalogSaga.find_by(source_key: @source_key, root_path: root)
    series = MediaCollection.in_source_key(@source_key).find_by(relative_path: root, kind: "series")
    candidates = []
    candidates << [series, "series", "series_root"] if series
    pattern = "#{MediaItem.sanitize_sql_like(root)}/%"
    MediaItem.in_source_key(@source_key).where("relative_path LIKE ? ESCAPE '\\'", pattern).find_each(batch_size: BATCH_SIZE) do |entry|
      # SQLite LIKE is case insensitive; require an exact catalog boundary too.
      next unless entry.relative_path.start_with?("#{root}/") && entry.kind != "track"

      role, evidence = role_for(entry, root, series)
      candidates << [entry, role, evidence] if role
    end
    roles = candidates.map(&:second)
    movie_root = candidate_root("#{root}/sentinel") == root && (MOVIE_FOLDERS.include?(MediaText.normalize(root.split("/")[1])) ||
      root.split("/").any? { |part| SAGA_FOLDERS.include?(MediaText.normalize(part)) })
    distinct = CatalogSagaWorks.new(candidates.map { |entry, role, _evidence| [entry, role, confirmed && role.in?(%w[series movie])] }).qualified?
    qualifies = distinct && (series && roles.include?("episode") || (confirmed || movie_root) && roles.count("movie") >= 2)
    return unless saga || qualifies
    return saga unless qualifies || saga.qualified?

    # A path newly appearing around existing metadata members must not split
    # an already curated saga or duplicate a member in the catalogue.
    occupied = CatalogSagaMember.where(media_item_id: candidates.map(&:first).grep(MediaItem).map(&:id))
      .or(CatalogSagaMember.where(media_collection_id: candidates.map(&:first).grep(MediaCollection).map(&:id)))
      .joins(:catalog_saga).where(catalog_sagas: { source_key: @source_key })
    occupied = occupied.where.not(catalog_saga_id: saga.id) if saga
    occupied_refs = occupied.map(&:reference).to_set
    return if saga.nil? && occupied_refs.any?

    saga ||= CatalogSaga.create_or_find_by!(source_key: @source_key, root_path: root) do |record|
      record.title = series&.display_title.presence || root.split("/").last
    end
    changed = false
    saga.with_lock do
      refs = saga.members.to_a.index_by(&:reference)
      candidates.each do |entry, role, evidence|
        reference = "#{entry.is_a?(MediaCollection) ? 'collection' : 'item'}:#{entry.id}"
        next if occupied_refs.include?(reference)

        explicit = confirmed && role.in?(%w[series movie])
        if (member = refs[reference])
          if explicit && member.decision == "auto"
            member.update!(evidence: "manual", decision: "included")
            changed = true
          end
          next
        end

        saga.members.create!(role: role, evidence: (explicit ? "manual" : evidence), decision: (explicit ? "included" : "auto"),
          media_item: (entry if entry.is_a?(MediaItem)), media_collection: (entry if entry.is_a?(MediaCollection)))
        changed = true
      end
      saga.request_generation! if changed
    end
    saga
  end

  def role_for(entry, root, series)
    folders = entry.relative_path.delete_prefix("#{root}/").split("/")[0...-1].map { |part| MediaText.normalize(part) }
    return ["ova", "explicit_ova_folder"] if (folders & OVA_FOLDERS).any?
    return ["extra", "explicit_extra_folder"] if (folders & EXTRA_FOLDERS).any?
    return ["movie", "same_root_movie"] if entry.kind == "movie"
    return ["episode", "series_membership"] if series && entry.kind == "episode" && entry.media_collection_id == series.id

    nil
  end
end
