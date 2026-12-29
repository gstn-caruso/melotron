# A daily bounded fingerprint check catches the monthly rotation and lost
# notifications even if Bastion was off. Identical failed requests are never
# retried; event-triggered checks follow the same path.
class RequestCatalogSectionDesignsJob < ApplicationJob
  limits_concurrency key: ->(source_key = nil, _surfaces = nil) { source_key || "monthly" }, duration: 10.minutes, on_conflict: :block

  def perform(source_key = nil, surfaces = nil)
    source = MediaSource.new
    return unless source.configured? && (source_key.nil? || source_key == source.key)

    enabled = CatalogSectionDesignPolicy.enabled_surfaces
    selected = surfaces ? enabled & Array(surfaces) : enabled
    locale = CatalogSectionDesignPolicy.locale
    return if selected.empty? || locale.nil?

    period = Date.current.beginning_of_month
    selected.each do |surface|
      inventory = CatalogSectionInventory.new(source_key: source.key, surface: surface, locale: locale, period: period)
      next if inventory.empty?

      plan = CatalogSectionPlan.create_or_find_by!(source_key: source.key, surface: surface, locale: locale, period: period)
      plan.request_generation!(inventory.signature)
    end
  end
end
