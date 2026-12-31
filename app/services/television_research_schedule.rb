# One bounded country opportunity a day, not one turn per channel. Failed
# uncertain work remains a durable global admission blocker.
class TelevisionResearchSchedule
  TTL = 7.days

  def initialize(model: TelevisionResearchModel.new, admission: CatalogResearchAdmission.new, cooldowns: CatalogResearchCooldowns.new(MediaSource.new))
    @model, @admission, @cooldowns = model, admission, cooldowns
  end

  def tick(country: nil, now: Time.current)
    return false unless @model.enabled?
    CatalogProviderLookupLock.synchronize do
      return false if @admission.blocked? || !@admission.available?(now: now)
      return false unless @cooldowns.permits_groups?(["wikidata"], now: now)
      return false if TelevisionResearchAttempt.where("started_at >= ?", now.utc.beginning_of_day).exists?

      due = @model.countries.select do |code|
        @model.allows?(code) && !TelevisionResearchAttempt.where(country: code).where("started_at > ?", now - TTL).exists?
      end
      selected = country || due.min_by { |code| [TelevisionResearchAttempt.where(country: code).maximum(:started_at)&.to_i || 0, code] }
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
