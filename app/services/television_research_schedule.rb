# One bounded country opportunity a day, not one turn per channel. Failed
# uncertain work remains a durable global admission blocker.
class TelevisionResearchSchedule
  TTL = 7.days
  Availability = Data.define(:status, :countries)

  def initialize(model: TelevisionResearchModel.new, admission: CatalogResearchAdmission.new, cooldowns: CatalogResearchCooldowns.new(MediaSource.new), sleeper: ->(seconds) { sleep(seconds) })
    @model, @admission, @cooldowns, @sleeper = model, admission, cooldowns, sleeper
  end

  # Read-only advisory state for the administrator. The actual job repeats
  # every admission check while holding the shared provider lock.
  def availability(now: Time.current)
    return Availability.new(:blocked, []) if @admission.blocked?
    return Availability.new(:disabled, []) unless @model.enabled?
    return Availability.new(:budget, []) unless @admission.available?(now: now)
    return Availability.new(:cooldown, []) unless @cooldowns.permits_groups?(["wikidata"], now: now)
    return Availability.new(:waiting, []) if TelevisionResearchAttempt.where("started_at >= ?", now.utc.beginning_of_day).exists?

    allowed = @model.countries.select { |code| @model.allows?(code) }
    last_attempts = TelevisionResearchAttempt.where(country: allowed).group(:country).maximum(:started_at)
    due = allowed.reject { |code| last_attempts[code] && last_attempts[code] > now - TTL }
      .sort_by { |code| [last_attempts[code]&.to_i || 0, code] }
    return Availability.new(:waiting, []) if due.empty?
    ready = @model.ready_countries(requested: due)
    Availability.new(ready.empty? ? :host_unavailable : :available, ready.freeze)
  end

  def automatic_due?(now:) = @model.automatic? && availability(now: now).status == :available

  def tick(country: nil, now: Time.current)
    return false unless @model.enabled?
    CatalogProviderLookupLock.synchronize do
      due = availability(now: now).countries
      selected = country || due.first
      return false unless due.include?(selected)

      CatalogResearchPacing.around(sleeper: @sleeper) { perform(selected, now) }
    end
  rescue CatalogProviderLookupLock::Busy
    false
  end

  private

  def known_references(country)
    contract = MelotronCodexSaga::TelevisionResearchProtocol
    configured = TelevisionChannel.where(country:country).where.not(youtube_id:[nil,""]).order(id: :desc).limit(contract::MAX_KNOWN)
      .pluck(:youtube_id).map { |id| "youtube_video:#{id}" }
    candidates = TelevisionChannelCandidate.where(country:country).order(id: :desc).limit(contract::MAX_KNOWN)
      .pluck(:provider,:provider_id).map { |provider,id| "#{provider}:#{id}" }
    (configured + candidates).uniq.select { |reference| contract.known?([reference]) }.first(contract::MAX_KNOWN)
  end

  def perform(country, now)
    contract = MelotronCodexSaga::TelevisionResearchProtocol
    cursor = TelevisionResearchAttempt.where(country:country,state:"completed").order(id: :desc).pick(:cursor_next)
    observed = TelevisionResearchAttempt.last_observation(country:country,cursor:cursor)
    known = known_references(country)
    data = contract.inventory(contract.request(country:country,cursor:cursor,known:known,observed:observed))
    attempt = TelevisionResearchAttempt.create!(country: country, state: "running", started_at: now, cursor_start: cursor)
    result = @model.generate(country:country,cursor:cursor,known:known,observed:observed)
    received = true
    publication = contract.validate_result(data,result)
    map = TelevisionMap.new
    TelevisionChannelCandidate.transaction do
      publication.fetch("candidates").each { |row| TelevisionChannelCandidate.record!(row, map: map) }
      attempt.finish!(state: "completed", metrics: @model.attempt_metrics, cursor_next: publication["next_cursor"], observation: publication.fetch("observation"), now: Time.current)
    end
    true
  rescue MelotronCodexSaga::Unavailable, ActiveRecord::RecordInvalid => error
    unsent = error.is_a?(MelotronCodexSaga::NotSubmitted)
    uncertain = error.is_a?(MelotronCodexSaga::EntityResearchFailure) ? error.uncertain : !received && !unsent
    if error.is_a?(MelotronCodexSaga::EntityResearchFailure) && error.cooldown
      @cooldowns.remember(error.cooldown)
    elsif error.is_a?(MelotronCodexSaga::ProviderCooldown)
      @cooldowns.remember(error)
    end
    metrics = unsent ? {"turn_started"=>false,"tokens"=>nil} : @model.attempt_metrics
    attempt&.finish!(state: "failed", metrics: metrics, blocking_failure: uncertain)
    false
  end
end
