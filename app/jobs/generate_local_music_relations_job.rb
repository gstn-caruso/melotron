class GenerateLocalMusicRelationsJob < ApplicationJob
  limits_concurrency key: "local-music-relations", duration: 10.minutes, on_conflict: :block

  def perform(id,token,model:LocalMusicRelationsModel.new)
    source=MediaSource.new
    plan=LocalMusicRelationPlan.find_by(id:id,source_key:source.key)
    return unless plan && model.allows?(plan.reference)
    CatalogProviderLookupLock.synchronize do
      return unless plan.claim(token)
      entry=LocalMusicRelationsInput.resolve(source,plan.reference)
      return plan.fail_request(token) unless entry
      input=LocalMusicRelationsInput.new(source:source,entry:entry)
      # Unchanged metadata never generates another turn. An empty shortlist
      # is a legitimate empty publication, not a request for invented links.
      payload=if input.empty?
        []
      elsif plan.signature==input.signature && plan.seed_signature==input.seed_signature && plan.publication.is_a?(Array)
        plan.publication
      else
        input.publication(model.generate(input))
      end
      plan.publish(token,input,payload,source:source)
    end
  rescue CatalogProviderLookupLock::Busy
    # Leave pending work for the bounded durable recovery job.
    nil
  rescue MelotronCodexSaga::Unavailable
    plan&.fail_request(token)
  end
end
