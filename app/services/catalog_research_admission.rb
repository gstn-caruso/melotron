# Common budget and fail-closed ledger across public work, director and TV
# research. Callers acquire CatalogProviderLookupLock before checking/claiming.
class CatalogResearchAdmission
  PREFIX = "entity:"
  MAX_DAY = 120
  DEFAULT_DAY = 24
  MAX_HOUR = 20

  def available?(now:)
    attempts_since(now.utc.beginning_of_day) < daily_limit && attempts_since(now - 1.hour, cover_end: true) < MAX_HOUR
  end

  def last_daily_slot?(now:)
    daily_limit.positive? && attempts_since(now.utc.beginning_of_day) == daily_limit - 1
  end

  def blocked?(except_research_id: nil)
    rows = blocking_rows
    rows = rows.where.not(id: except_research_id) if except_research_id
    rows.exists? || blocking_director_plans.exists? || TelevisionResearchAttempt.blocking.exists?
  end

  private

  def rows
    PublicWorkResearch.where("input_signature LIKE ?", "#{PREFIX}%")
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
    # Old work claims predate telemetry; do not count them again when a
    # durable attempt exists. A slow turn can span an hourly boundary.
    ledger = PublicWorkResearchAttempt.all
    legacy = rows.where.not(id: ledger.select(:public_work_research_id))
    current = cover_end ? ledger.where("started_at >= ? OR finished_at >= ?", since, since) : ledger.where("started_at >= ?", since)
    television = cover_end ? TelevisionResearchAttempt.where("started_at >= ? OR finished_at >= ?", since, since) : TelevisionResearchAttempt.where("started_at >= ?", since)
    current.count + legacy.where("attempted_at >= ?", since).count + DirectorRelationPlan.where("attempted_at >= ?", since).count + television.count
  end

  def daily_limit
    requested = Integer(ENV.fetch("MELOTRON_ENTITY_RESEARCH_DAILY_LIMIT", DEFAULT_DAY.to_s), exception: false)
    requested&.between?(1, MAX_DAY) ? requested : 0
  end
end
