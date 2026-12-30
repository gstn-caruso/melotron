# A tick is an opportunity, never an entitlement to a model call.
# Faulted/uncertain scheduler attempts stop subsequent launches; an operator
# must inspect and reset explicitly. The row itself is never blindly retried.
class CatalogResearchSchedule
  TTL = 30.days
  MAX_DAY = 120
  DEFAULT_DAY = 24
  MAX_HOUR = 20
  attr_reader :last_outcome
  PREFIX = "entity:"
  def initialize(source:, inventory: CatalogResearchInventory.new(source), model_factory: ->(seed) { CatalogEntityResearchModel.new(seed, source: source) }, cooldowns: CatalogResearchCooldowns.new(source), sleeper: ->(seconds) { sleep(seconds) })
    @source, @inventory, @model_factory, @sleeper, @cooldowns = source, inventory, model_factory, sleeper, cooldowns
  end

  def tick(now: Time.current)
    @last_outcome = :disabled
    return unless CatalogEntityResearchModel.enabled?
    CatalogProviderLookupLock.synchronize do
      return unless MediaSource.new.key == @source.key
      @last_outcome = :blocked
      return if blocked?
      @last_outcome = :budget
      return unless budget_available?(now)
      @last_outcome = :idle
      return if refresh_director_relations(now)
      seed = due_seed(now)
      return unless seed
      perform_seed(seed, now)
    end
  rescue CatalogProviderLookupLock::Busy
    @last_outcome = :busy
    nil
  end

  # No UI or recurring caller. An operator must verify the historical
  # invalid_bindings diagnosis from the fixed Net::HTTP return path and
  # attest the exact failed ledger row/tokens before a single attended retry.
  def retry_reviewed_transport(kind:, seed_id:, attempt_id:, expected_total_tokens:, diagnostic:, now: Time.current)
    @last_outcome = :disabled
    return unless CatalogEntityResearchModel.enabled?
    CatalogProviderLookupLock.synchronize do
      return unless MediaSource.new.key == @source.key
      @last_outcome = :blocked
      row = rows.find_by(seed_kind: kind, seed_id: seed_id, state: "failed")
      return unless row && !blocking_rows.where.not(id: row.id).exists? && !blocking_director_plans.exists?
      review = { attempt_id: attempt_id, expected_total_tokens: expected_total_tokens, diagnostic: diagnostic }
      return unless row.reviewed_transport_attempt(review)
      @last_outcome = :budget
      return unless budget_available?(now)
      @last_outcome = :idle
      seed = @inventory.seeds.find { |value| value.kind == kind && value.id == seed_id }
      return unless seed && @cooldowns.permits?(seed, now: now)
      perform_seed(seed, now, review: review)
    end
  rescue CatalogProviderLookupLock::Busy
    @last_outcome = :busy
    nil
  end

  private

  def perform_seed(seed, now, review: nil)
    # Respect provider pacing across the transition between ordinary metadata
    # and the separate host process.
    @sleeper.call(1.1)
    begin
      result = PublicWorkResearch.refresh(kind: seed.kind, seed_id: seed.id, model: @model_factory.call(seed),
        signature: signature(seed), now: now, ttl: TTL, reviewed_transport_failure: review)
      @last_outcome = result ? :published : :failed
      result
    ensure
      @sleeper.call(1.1)
    end
  end

  def budget_available?(now)
    attempts_since(now.utc.beginning_of_day) < daily_limit && attempts_since(now - 1.hour, cover_end: true) < MAX_HOUR
  end

  def rows
    PublicWorkResearch.where("input_signature LIKE ?", "#{PREFIX}%")
  end

  def blocked?
    blocking_rows.exists? || blocking_director_plans.exists?
  end

  def blocking_rows
    rows.where(state: "running")
      .or(rows.where(state: "failed").where.not(seed_kind: "director"))
      .or(rows.where(state: "failed", seed_kind: "director", blocking_failure: true))
  end

  def blocking_director_plans
    DirectorRelationPlan.where(state: "running").or(DirectorRelationPlan.where(state: "failed", blocking_failure: true))
  end

  def attempts_since(since, cover_end: false)
    # New general attempts are durable even across host restarts. Old general
    # claims predating telemetry still count conservatively, without counting
    # the same dossier twice.
    ledger = PublicWorkResearchAttempt.all
    legacy = rows.where.not(id: ledger.select(:public_work_research_id))
    # Hourly admission happened somewhere between claim and finish; using
    # both endpoints is conservative around a slow turn/window boundary.
    current = cover_end ? ledger.where("started_at >= ? OR finished_at >= ?", since, since) : ledger.where("started_at >= ?", since)
    current.count + legacy.where("attempted_at >= ?", since).count + DirectorRelationPlan.where("attempted_at >= ?", since).count
  end

  # Same bounded scheduler and provider lock, not one job per director.
  # Re-evaluate an explicit pilot at most every fifteen minutes; changed
  # identities/facts produce new signatures, unchanged candidates cost no turn.
  def refresh_director_relations(now)
    model = DirectorRelationsModel.new
    return false unless model.enabled?
    identity = model.identities.find do |person|
      plan = DirectorRelationPlan.find_by(source_key: @source.key, provider: person.provider, person_id: person.id)
      !plan || (!%w[running failed].include?(plan.state) && (!plan.checked_at || plan.checked_at <= now - 15.minutes)) &&
        (!plan.attempted_at || plan.attempted_at <= now - 1.day)
    end
    return false unless identity

    result = DirectorRelationPlan.refresh(source: @source, identity: identity, model: model, now: now)
    plan = DirectorRelationPlan.find_by(source_key: @source.key, provider: identity.provider, person_id: identity.id)
    @last_outcome = :failed if plan&.state == "failed"
    @last_outcome = :published if result
    true
  end

  def daily_limit
    requested = Integer(ENV.fetch("MELOTRON_ENTITY_RESEARCH_DAILY_LIMIT", DEFAULT_DAY.to_s), exception: false)
    requested&.between?(1, MAX_DAY) ? requested : 0
  end

  def signature(seed) = "#{PREFIX}#{seed.signature}"

  def due_seed(now)
    seeds = @inventory.seeds.select { |seed| @cooldowns.permits?(seed, now: now) }
    keys = seeds.group_by(&:kind)
    records = keys.flat_map { |kind, values| PublicWorkResearch.where(seed_kind: kind, seed_id: values.map(&:id)).to_a }
      .index_by { |row| [row.seed_kind, row.seed_id] }
    seeds.select do |seed|
      row = records[[seed.kind, seed.id]]
      row.nil? || (row.due?(signature: signature(seed), now: now, ttl: TTL) &&
        (row.input_signature.to_s.start_with?(PREFIX) || row.attempted_at.nil? || row.attempted_at <= now - TTL))
    end.min_by do |seed|
      row = records[[seed.kind, seed.id]]
      [row&.attempted_at ? 1 : 0, CatalogResearchSeed::PRIORITY.index(seed.kind) || 99,
        row&.attempted_at&.to_i || 0, seed.id]
    end
  end
end
