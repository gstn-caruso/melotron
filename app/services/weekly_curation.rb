class WeeklyCuration
  Unavailable = LocalWeeklyModel::Unavailable

  def self.model
    LocalWeeklyModel.configured_name
  end

  def initialize(profile, source, week: Date.current.beginning_of_week, model: LocalWeeklyModel.new)
    @profile = profile
    @source = source
    @week = week
    @model = model
    @candidates = WeeklyCatalogCandidates.new(profile, source, week: week)
  end

  def shelves
    if @model.enabled?
      edition = @profile.weekly_editions.create_or_find_by!(source_key: @source.key, week: @week, locale: I18n.locale.to_s)
      if edition.shelves.present?
        saved = @candidates.resolve(edition.shelves)
        return saved if saved.present?
      end
      edition.request_generation
    end

    @candidates.fallback_shelves
  end

  def generate
    pool = @candidates.pool
    return [] if pool.empty? || !@model.enabled?

    contract = WeeklyShelfContract.new(pool)
    prompt = contract.prompt(week: @week, locale: I18n.locale, activity: @candidates.activity)
    contract.normalize(ask_model(prompt))
  end

  private

  def ask_model(prompt)
    @model.generate(prompt: prompt, schema: WeeklyShelfContract.schema, seed: @week.jd)
  end
end
