# Explicitly scoped saga artwork refresh. The same identifying-work policy as
# the UI chooses a real member, even when its cover is not yet available.
class CatalogSagaCoverImport
  MAX_SAGAS = 3

  def initialize(source, posters: CommercialPosters.new(source))
    @source, @posters = source, posters
  end

  def call(saga_ids)
    return 0 unless @source.configured? && valid_scope?(saga_ids)

    sagas = CatalogSaga.in_source_key(@source.key).where(id: saga_ids)
      .includes(members: [:media_item, :media_collection]).index_by(&:id)
    return 0 unless sagas.size == saga_ids.size

    entries = saga_ids.filter_map do |id|
      saga = sagas.fetch(id)
      next unless saga.qualified?

      member = saga.poster_import_member
      next unless member && %w[movie series].include?(member.role) && member.visible?

      entry = member.entry
      entry unless CatalogSagaArtwork.new(entry).cover_route_params
    end.uniq
    @posters.import_verified(entries)
  end

  private

  def valid_scope?(ids)
    ids.is_a?(Array) && ids.size.between?(1, MAX_SAGAS) &&
      ids.all? { |id| id.is_a?(Integer) && id.positive? } && ids.uniq.size == ids.size
  end
end
