class RecoverCatalogSectionPlansJob < ApplicationJob
  def perform
    source = MediaSource.new
    return unless source.configured?

    plans = CatalogSectionPlan.where(source_key: source.key, surface: CatalogSectionDesignPolicy.enabled_surfaces)
    plans.where(state: "pending", period: ..Date.current.beginning_of_month.prev_month)
      .find_each { |plan| plan.with_lock { plan.update!(state: "disabled") if plan.state == "pending" } }
    plans.where(state: "pending", period: Date.current.beginning_of_month, requested_at: ..CatalogSectionPlan::RECOVERY_INTERVAL.ago).find_each do |plan|
      plan.enqueue_generation(plan.request_token)
    end
    plans.where(state: "running", started_at: ..CatalogSectionPlan::RECOVERY_INTERVAL.ago).find_each do |plan|
      plan.with_lock do
        if plan.state == "running" && plan.started_at < CatalogSectionPlan::RECOVERY_INTERVAL.ago
          plan.update!(state: "failed", failure: "interrupted")
        end
      end
    end
  end
end
