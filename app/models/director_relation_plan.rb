require "securerandom"

# A source-specific selection, not a globally cached public dossier. This
# source-specific slice accepts an explicit guarded model adapter.
class DirectorRelationPlan < ApplicationRecord
  def self.refresh(source:, identity:, model:, now: Time.current)
    return false unless identity && source.configured? && model.allows?(identity)

    input = DirectorRelationsInput.new(source: source, identity: identity)
    plan = create_or_find_by!(source_key: source.key, provider: identity.provider, person_id: identity.id)
    token = plan.with_lock do
      next if %w[running failed].include?(plan.state)
      plan.update!(checked_at: now)
      next if plan.state == "completed" && plan.signature == input.signature
      # A single attempt per identity per rolling day keeps latest attempts
      # sufficient for the shared daily/hourly budget and avoids repeated
      # turns while several related metadata imports are in flight.
      next if plan.attempted_at && plan.attempted_at > now - 1.day

      SecureRandom.hex(16).tap do |claim|
        plan.update!(state: "running", request_token: claim, attempted_at: (now unless input.candidates.empty?) || plan.attempted_at)
      end
    end
    return false unless token

    inventory = input.inventory
    submitted = input.candidates.any?
    result = model.generate(inventory) if submitted
    received = true
    publication = submitted ? input.publication(result) : []
    current = DirectorRelationsInput.new(source: source, identity: identity)
    plan.with_lock do
      next false unless plan.request_token == token && plan.state == "running"
      if current.signature != input.signature || MediaSource.new.key != source.key
        plan.update!(state: "idle", request_token: nil)
        next false
      end
      plan.update!(state: "completed", request_token: nil, signature: input.signature,
        publication: publication, generated_at: Time.current)
      true
    end
  rescue MelotronCodexSaga::Unavailable => error
    uncertain = if error.is_a?(MelotronCodexSaga::EntityResearchFailure)
      error.uncertain
    else
      submitted && !received
    end
    plan&.with_lock do
      plan.update!(state: "failed", request_token: nil, blocking_failure: !!uncertain) if token && plan.request_token == token
    end
    false
  end

  def self.cards_for(source:, identity:, items:, series:)
    plan = find_by(source_key: source.key, provider: identity.provider, person_id: identity.id, state: "completed")
    return [] unless plan&.publication.is_a?(Array)

    DirectorRelationsInput.cards_for(identity: identity, publication: plan.publication, items: items, series: series)
  end
end
