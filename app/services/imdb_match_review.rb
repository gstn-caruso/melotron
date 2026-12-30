class ImdbMatchReview
  def initialize(source = MediaSource.new, catalog: ImdbCatalog.new(source))
    @source = source
    @catalog = catalog
  end

  def decide(directory:, kind:, local_id:, imdb_id:, action:)
    raise ArgumentError, "Usá confirm o reject." unless %w[confirm reject].include?(action)

    entry = target(kind, local_id)
    identity = entry.imdb_match_identity
    match = @catalog.verified_match(directory: directory, kind: kind, imdb_id: imdb_id)
    accepted = entry.with_current_catalog_lock do
      unless entry.available? && entry.source_key == @source.key && entry.imdb_match_identity == identity
        raise ArgumentError, "El título local cambió durante la verificación."
      end

      decision = if action == "confirm"
        confirm(entry, identity, match)
      else
        reject(entry, identity, match.imdb_id)
      end
      fresh = entry.reload_current_catalog_entry
      CatalogSagaRelationshipDiscovery.new(@source.key).incorporate([fresh]) if fresh
      decision
    end
    accepted || raise(ArgumentError, "El título local cambió durante la verificación.")
  end

  private

  def target(kind, id)
    model = case kind
    when "movie" then MediaItem
    when "series" then CatalogGroup
    else raise ArgumentError, "Usá movie o series."
    end
    model.in_source(@source).find_by!(id: id, kind: kind)
  end

  def confirm(entry, identity, match)
    decisions = entry.imdb_match_decisions.where(media_identity: identity)
    decisions.where(status: "confirmed").where.not(imdb_id: match.imdb_id).update_all(status: "rejected", updated_at: Time.current)
    decision = decisions.find_or_initialize_by(imdb_id: match.imdb_id)
    decision.update!(status: "confirmed")
    @catalog.publish_verified_match(entry, match)
    decision
  end

  def reject(entry, identity, imdb_id)
    if entry.official_imdb_match&.imdb_id == imdb_id || entry.manually_confirmed_imdb_id == imdb_id
      raise ArgumentError, "Ese título ya tiene un vínculo. Confirmá otro ID si querés corregirlo."
    end

    decision = entry.imdb_match_decisions.where(media_identity: identity).find_or_initialize_by(imdb_id: imdb_id)
    decision.update!(status: "rejected")
    decision
  end
end
