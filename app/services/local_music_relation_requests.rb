# A cheap, bounded after-commit signal. It creates at most one pending job
# per explicit pilot seed; repeated imports only set an existing dirty bit.
class LocalMusicRelationRequests
  def self.fingerprint(entry)
    return unless LocalMusicRelationsModel.new.enabled?
    return unless entry.kind=="album" || (entry.kind=="track" && entry.media_collection_id.nil?)
    LocalMusicRelationsInput.seed_signature(entry)
  end

  def self.notify_entry(entry,previous:)
    notify_source(entry.source_key) if previous && previous!=fingerprint(entry)
  end

  def self.notify_source(source_key)
    model=LocalMusicRelationsModel.new
    return unless model.enabled? && MediaSource.new.key==source_key
    ActiveRecord.after_all_transactions_commit do
      LocalMusicRelationsModel.pilot.each do |reference|
        next unless model.allows?(reference)
        LocalMusicRelationPlan.create_or_find_by!(source_key:source_key,reference:reference).mark_dirty!
      end
    end
  end
end
