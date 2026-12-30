require "securerandom"

# Durable dirty intent and one queued/running request per configured seed.
# Failed inference is never automatically retried, even on a later import.
class LocalMusicRelationPlan < ApplicationRecord
  RECOVERY_INTERVAL=15.minutes
  MAX_ENQUEUE_ATTEMPTS=3
  validates :source_key,:reference,presence:true
  validates :state,inclusion:{in:%w[idle pending running completed failed]}

  def self.cards_for(entry,source:)
    plan=find_by(source_key:source.key,reference:LocalMusicRelationsInput.reference(entry),state:"completed",dirty:false)
    return [] unless plan && plan.seed_signature==LocalMusicRelationsInput.seed_signature(entry) && plan.publication.is_a?(Array)
    refs=[]
    artists=Hash.new(0)
    plan.publication.first(5).filter_map do |card|
      candidate=LocalMusicRelationsInput.valid_card(source,entry,card)
      next unless candidate && !refs.include?(card["ref"])
      artist=MediaText.normalize(candidate.display_artist)
      next if artists[artist]>=2
      refs << card["ref"]
      artists[artist]+=1
      [candidate,MelotronCodexSaga::LocalMusicRelationsProtocol.reason(card.fetch("facts"))]
    end
  end

  def mark_dirty!
    token=with_lock do
      next if state=="failed"
      if %w[pending running].include?(state)
        update!(dirty:true) unless dirty?
        next
      end
      new_token=SecureRandom.hex(16)
      update!(dirty:true,state:"pending",request_token:new_token,enqueued_at:nil,enqueue_attempts:0)
      new_token
    end
    enqueue(token) if token
  end

  def enqueue(token)
    allowed=with_lock do
      next unless state=="pending" && request_token==token
      next if enqueued_at && enqueued_at>RECOVERY_INTERVAL.ago
      if enqueue_attempts>=MAX_ENQUEUE_ATTEMPTS
        update!(state:"failed")
        next
      end
      update!(enqueued_at:Time.current,enqueue_attempts:enqueue_attempts+1)
      true
    end
    GenerateLocalMusicRelationsJob.set(wait:30.seconds).perform_later(id,token) if allowed
  rescue ActiveJob::EnqueueError,SolidQueue::Job::EnqueueError,ActiveRecord::ActiveRecordError
    false
  end

  def claim(token)
    with_lock do
      next false unless state=="pending" && token==request_token
      update!(state:"running",dirty:false)
      true
    end
  end

  def fail_request(token)
    with_lock { update!(state:"failed") if state=="running" && request_token==token }
  end

  def publish(token,input,payload,source:)
    refresh=false
    saved=with_lock do
      next false unless state=="running" && request_token==token
      entry=LocalMusicRelationsInput.resolve(source,reference) if MediaSource.new.key==source.key
      unless entry
        update!(state:"failed",dirty:true)
        next false
      end
      current=LocalMusicRelationsInput.new(source:source,entry:entry) if entry
      if !current || current.signature!=input.signature || current.seed_signature!=input.seed_signature
        update!(state:"completed",dirty:true)
        refresh=true
        next false
      end
      update!(state:"completed",dirty:false,signature:input.signature,seed_signature:input.seed_signature,
        publication:payload,generated_at:(generated_at || Time.current if signature==input.signature) || Time.current)
      true
    end
    mark_dirty! if refresh
    saved
  end
end
