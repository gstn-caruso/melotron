class GenerateCatalogSectionPlanJob < ApplicationJob
  limits_concurrency key: ->(_id, _token) { "astra-section-editorial" }, duration: 10.minutes, on_conflict: :block

  def perform(id, token)
    source = MediaSource.new
    return unless source.configured?

    plan = CatalogSectionPlan.find_by(id: id, source_key: source.key)
    return unless plan

    if plan.period == Date.current.beginning_of_month && CatalogSectionDesignPolicy.enabled_surfaces.include?(plan.surface)
      CatalogSectionGeneration.new(plan).generate(token)
    elsif plan.claim(token)
      plan.finish(token, state: "disabled", failure: nil)
    end
  end
end
