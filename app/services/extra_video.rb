# Extras are recognized from the persisted, source-scoped saga role, or an
# explicit indexed extra folder in their series. This never probes media.
class ExtraVideo
  def initialize(entry)
    @entry = entry
  end

  def extra?
    return false if @entry.audio?

    if CatalogSagaMember.joins(:catalog_saga).where(media_item_id: @entry.id, role: "extra",
      catalog_sagas: { source_key: @entry.source_key }).where.not(decision: "excluded").exists?
      return true
    end

    return false if @entry.media_collection&.declared_release?

    root = @entry.media_collection&.relative_path
    return false unless root && @entry.relative_path.start_with?("#{root}/")

    folders = @entry.relative_path.delete_prefix("#{root}/").split("/")[0...-1].map { |part| MediaText.normalize(part) }
    (folders & CatalogSagaDiscovery::EXTRA_FOLDERS).any? ||
      (@entry.season.nil? && @entry.episode.nil? && MediaText.normalize(@entry.title).match?(/\A(?:opening|ending)(?:\s|\z)/))
  end
end
