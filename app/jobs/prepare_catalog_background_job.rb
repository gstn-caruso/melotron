class PrepareCatalogBackgroundJob < ApplicationJob
  limits_concurrency key: ->(source_key, reference) { "#{source_key}:#{reference}" }, duration: 2.minutes, on_conflict: :block

  def perform(source_key, reference)
    return unless MediaSource.new.key == source_key
    entry = CatalogWorkDesignInput.resolve(source_key, reference)
    return unless CatalogBackgroundRequests.enabled?(entry)
    # Wait for a requested Luna editorial decision so Sol does not design
    # twice around the same import. A successful completion signals the work.
    return if entry.is_a?(CatalogSaga) && %w[pending running].include?(entry.generation_state)

    model = CatalogWorkDesignModel.new
    design = CatalogWorkDesign.find_by(source_key: source_key, reference: reference, locale: "es")
    previous = design&.poster_snapshot
    snapshot = CatalogPosterArtwork.new.snapshot(entry, previous: previous)
    unless snapshot
      # A subsequent request must capture current evidence. Keep prior
      # publication/cover bytes, but no background without a valid snapshot.
      design&.with_lock { design.update!(poster_snapshot: nil) if previous && design.poster_snapshot == previous }
      return
    end

    CatalogWorkDesign.request(entry, locale: :es, model: model, poster_snapshot: snapshot)
  end
end
