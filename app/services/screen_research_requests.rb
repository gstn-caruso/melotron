# Only the small configured public pilot is considered after metadata refresh.
# An unchanged completed or uncertain request is never enqueued again.
class ScreenResearchRequests
  def self.notify_source(source_key, kind: nil, model: ScreenResearchModel.new)
    return if CatalogEntityResearchModel.enabled?
    return unless model.enabled? && MediaSource.new.key == source_key
    ActiveRecord.after_all_transactions_commit do
      ScreenResearchModel.pilot.each do |reference|
        next unless model.allows?(reference) && (kind.nil? || reference.start_with?("#{kind}:"))
        input = ScreenResearchInput.find(source_key, reference)
        next unless input
        row = PublicWorkResearch.find_by(seed_kind: input.kind, seed_id: input.seed_id)
        next if row && !row.due?(signature: input.signature)

        begin
          RefreshScreenResearchJob.set(wait: 2.minutes).perform_later(source_key, reference)
        rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError, ActiveRecord::ActiveRecordError => error
          Rails.logger.warn("Screen research enqueue: #{error.class}")
        end
      end
    end
  end
end
