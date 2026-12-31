# One bounded country opportunity a day, not one turn per channel. Failed
# uncertain work remains a durable global admission blocker.
class TelevisionResearchSchedule
  TTL = 7.days
  Availability = Data.define(:status, :countries)

  def initialize(model: TelevisionResearchModel.new, admission: CatalogResearchAdmission.new, cooldowns: CatalogResearchCooldowns.new(MediaSource.new))
    @model, @admission, @cooldowns = model, admission, cooldowns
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
    Availability.new(due.empty? ? :waiting : :available, due.freeze)
  end

  def tick(country: nil, now: Time.current)
    return false unless @model.enabled?
    CatalogProviderLookupLock.synchronize do
      due = availability(now: now).countries
      selected = country || due.first
      return false unless due.include?(selected)

      perform(selected, now)
    end
  rescue CatalogProviderLookupLock::Busy
    false
  end

  private

  def perform(country, now)
    attempt = TelevisionResearchAttempt.create!(country: country, state: "running", started_at: now)
    result = @model.generate(country: country)
    received = true
    publication = MelotronCodexSaga::TelevisionResearchProtocol.validate_result({"country"=>country}, result)
    map = TelevisionMap.new
    TelevisionChannelCandidate.transaction do
      publication.fetch("candidates").each { |row| TelevisionChannelCandidate.record!(row, map: map) }
      attempt.finish!(state: "completed", metrics: @model.attempt_metrics, now: Time.current)
    end
    true
  rescue MelotronCodexSaga::Unavailable, ActiveRecord::RecordInvalid => error
    uncertain = error.is_a?(MelotronCodexSaga::EntityResearchFailure) ? error.uncertain : !received
    if error.is_a?(MelotronCodexSaga::EntityResearchFailure) && error.cooldown
      @cooldowns.remember(error.cooldown)
    elsif error.is_a?(MelotronCodexSaga::ProviderCooldown)
      @cooldowns.remember(error)
    end
    attempt&.finish!(state: "failed", metrics: @model.attempt_metrics, blocking_failure: uncertain)
    false
  end
end
