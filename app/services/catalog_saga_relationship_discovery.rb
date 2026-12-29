# Only verified, bounded groups are adopted. A folder or manual saga keeps
# its ID, and conflicting groups are never merged automatically.
class CatalogSagaRelationshipDiscovery
  MAX_WORKS = CatalogSagaEditorialInput::WORK_LIMIT

  def initialize(source_key)
    @source_key = source_key
  end

  def incorporate(entries, schedule_editorial: true)
    entries = entries.select { |entry| entry.source_key == @source_key && entry.available? && %w[movie series].include?(entry.kind) }
    relations = entries.to_h { |entry| [entry, CatalogSagaRelationship.for(entry)] }
    CatalogSaga.transaction do
      changed = reconcile(relations)
      relations.values.compact.uniq(&:key).each do |relation|
        saga = discover(relation)
        changed << saga if saga
      end
      changed.uniq.each { |saga| saga.request_generation!(enabled: schedule_editorial && CatalogSagaEditorial.model.enabled?) }
    end
  end

  def scan(limit:, after: nil, schedule_editorial: true)
    entries, continuation = page(limit, after)
    incorporate(entries, schedule_editorial: schedule_editorial)
    continuation
  end

  def preview(limit:, after: nil)
    entries, continuation = page(limit, after)
    candidates = entries.filter_map { |entry| CatalogSagaRelationship.for(entry) }
    { inspected: entries.size, candidates: candidates.size, candidate_groups: candidates.map(&:key).uniq.size,
      eligible_imdb: entries.count { |entry| ImdbItems::ID.match?(entry.catalog_imdb_id.to_s) }, next_cursor: continuation }
  end

  def page(limit, after)
    raise ArgumentError, "Invalid limit" unless (1..100).cover?(limit)
    scopes = [MediaItem.in_source_key(@source_key).where(kind: "movie"), MediaCollection.in_source_key(@source_key).where(kind: "series")]
    kind, id = after.to_s.split(":")
    raise ArgumentError, "Invalid cursor" if after && (!%w[movie series].include?(kind) || !id.to_s.match?(/\A\d+\z/))
    entries = scopes.flat_map do |scope|
      type = scope.model == MediaItem ? "movie" : "series"
      next [] if kind == "series" && type == "movie"
      scope = scope.where("id > ?", id.to_i) if kind == type
      scope.with_catalog_metadata_identities.order(:id).limit(limit + 1).to_a
    end
    batch = entries.first(limit)
    continuation = "#{batch.last.kind}:#{batch.last.id}" if entries.size > limit
    [batch, continuation]
  end

  private

  def discover(relation)
    entries = [MediaItem, MediaCollection].flat_map do |model|
      CatalogSagaRelationship.scope(model, @source_key, relation).with_catalog_metadata_identities.limit(MAX_WORKS + 1).to_a
    end
    return if entries.size > MAX_WORKS

    entries.select! { |entry| CatalogSagaRelationship.for(entry)&.key == relation.key }
    # Duplicate encodes of the same work are not a franchise. Without two
    # authoritative IDs, identical title/original-title and compatible years
    # are ambiguous, not proof of two distinct works.
    return unless entries.size >= 2 && entries.combination(2).none? { |left, right| possibly_same_work?(left, right) }

    CatalogSaga.transaction do
      memberships = memberships_for(entries)
      saga_ids = memberships.distinct.pluck(:catalog_saga_id)
      existing = CatalogSaga.in_source_key(@source_key).find_by(metadata_identity: relation.key)
      saga_ids |= [existing.id] if existing
      next if saga_ids.size > 1

      saga = CatalogSaga.in_source_key(@source_key).find(saga_ids.first) if saga_ids.one?
      next if saga&.metadata_identity.present? && saga.metadata_identity != relation.key
      # A single title shared by two differently named groups is not enough
      # to relabel a pre-existing manual or physical saga.
      next if saga && saga.metadata_identity.nil? && memberships.where(catalog_saga: saga).where.not(decision: "excluded").count < 2

      saga ||= CatalogSaga.create_or_find_by!(source_key: @source_key, root_path: "@metadata/#{relation.key}") do |record|
        record.title = relation.title
        record.metadata_identity = relation.key
      end
      saga.with_lock do
        saga.update!(metadata_identity: relation.key) if saga.metadata_identity.nil?
        changed = false
        entries.each do |entry|
          attributes = entry.is_a?(MediaItem) ? { media_item_id: entry.id } : { media_collection_id: entry.id }
          next if saga.members.exists?(attributes)

          saga.members.create!(attributes.merge(role: entry.kind, evidence: relation.key))
          changed = true
        end
        saga if changed
      end
    end
  end

  def possibly_same_work?(left, right)
    left_id = left.catalog_imdb_id
    right_id = right.catalog_imdb_id
    return left_id == right_id if left_id.present? && right_id.present?
    return false unless left.kind == right.kind

    left_titles = [left.title, left.original_title].compact.map { |title| MediaText.normalize(title) }.reject(&:blank?)
    right_titles = [right.title, right.original_title].compact.map { |title| MediaText.normalize(title) }.reject(&:blank?)
    same_title = (left_titles & right_titles).any?
    compatible_year = left.year.nil? || right.year.nil? || left.year == right.year
    same_title && compatible_year
  end

  def memberships_for(entries)
    CatalogSagaMember.where(media_item_id: entries.grep(MediaItem).map(&:id))
      .or(CatalogSagaMember.where(media_collection_id: entries.grep(MediaCollection).map(&:id)))
      .joins(:catalog_saga).where(catalog_sagas: { source_key: @source_key })
  end

  def reconcile(relations)
    keys = relations.to_h do |entry, relation|
      ["#{entry.is_a?(MediaItem) ? 'item' : 'collection'}:#{entry.id}", relation&.key]
    end
    memberships = memberships_for(relations.keys).where(decision: "auto")
      .where("evidence LIKE 'wikidata:%' OR evidence LIKE 'nfo:%'").includes(:catalog_saga)
    memberships.filter_map do |member|
      next if member.evidence == keys.fetch(member.reference)

      saga = member.catalog_saga
      member.destroy!
      saga
    end
  end
end
