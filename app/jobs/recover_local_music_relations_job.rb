class RecoverLocalMusicRelationsJob < ApplicationJob
  limits_concurrency key:"recover-local-music-relations",duration:5.minutes,on_conflict: :discard
  def perform
    source=MediaSource.new
    model=LocalMusicRelationsModel.new
    return unless source.configured? && model.enabled?
    # Seed newly enabled pilot refs and recover a lost enqueue, never retry an
    # uncertain running or failed model attempt.
    LocalMusicRelationsModel.pilot.each do |reference|
      plan=LocalMusicRelationPlan.create_or_find_by!(source_key:source.key,reference:reference)
      if plan.state=="pending"
        plan.enqueue(plan.request_token)
      elsif plan.state=="idle"
        plan.mark_dirty!
      elsif plan.state=="completed"
        entry=LocalMusicRelationsInput.resolve(source,reference)
        input=LocalMusicRelationsInput.new(source:source,entry:entry) if entry
        plan.mark_dirty! if input && (plan.signature!=input.signature || plan.seed_signature!=input.seed_signature)
      end
    end
  end
end
