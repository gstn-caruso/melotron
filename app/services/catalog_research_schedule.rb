# A tick is an opportunity, never an entitlement to a model call.
# Faulted/uncertain scheduler attempts stop subsequent launches; an operator
# must inspect and reset explicitly. The row itself is never blindly retried.
class CatalogResearchSchedule
  TTL = 30.days
  MAX_DAY = 120
  DEFAULT_DAY = 24
  PREFIX = "entity:"
  def initialize(source:, inventory: CatalogResearchInventory.new(source), model_factory: ->(seed) { CatalogEntityResearchModel.new(seed, source: source) }, sleeper: ->(seconds) { sleep(seconds) })
    @source, @inventory, @model_factory, @sleeper = source, inventory, model_factory, sleeper
  end

  def tick(now: Time.current)
    return unless CatalogEntityResearchModel.enabled?
    CatalogProviderLookupLock.synchronize do
      return unless MediaSource.new.key == @source.key
      return if blocked? || attempts_today(now) >= daily_limit
      seed = due_seed(now)
      return unless seed
      # Respect provider pacing across the transition between the ordinary
      # metadata process and the separate host research process.
      @sleeper.call(1.1)
      begin
        PublicWorkResearch.refresh(kind: seed.kind, seed_id: seed.id, model: @model_factory.call(seed),
          signature: signature(seed), now: now, ttl: TTL)
      ensure
        @sleeper.call(1.1)
      end
    end
  rescue CatalogProviderLookupLock::Busy
    nil
  end

  private

  def rows
    PublicWorkResearch.where("input_signature LIKE ?", "#{PREFIX}%")
  end

  def blocked?
    rows.where(state: %w[running failed]).exists?
  end

  def attempts_today(now)
    rows.where("attempted_at >= ?", now.utc.beginning_of_day).count
  end

  def daily_limit
    requested = Integer(ENV.fetch("MELOTRON_ENTITY_RESEARCH_DAILY_LIMIT", DEFAULT_DAY.to_s), exception: false)
    requested&.between?(1, MAX_DAY) ? requested : 0
  end

  def signature(seed) = "#{PREFIX}#{seed.signature}"

  def due_seed(now)
    cooldowns = CatalogResearchCooldowns.new(@source)
    seeds = @inventory.seeds.select { |seed| cooldowns.permits?(seed, now: now) }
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
