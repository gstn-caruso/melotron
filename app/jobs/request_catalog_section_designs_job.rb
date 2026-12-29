# A daily check catches the first day of each month even if Bastion was off.
# Fingerprints prevent repeated work; event-triggered checks use the same path.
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
      if surfaces.nil? && CatalogSectionPlan.where(source_key: source.key, surface: surface, locale: locale, period: period)
          .where.not(request_signature: nil).exists?
        next
      end

      inventory = CatalogSectionInventory.new(source_key: source.key, surface: surface, locale: locale, period: period)
      next if inventory.empty?

      plan = CatalogSectionPlan.create_or_find_by!(source_key: source.key, surface: surface, locale: locale, period: period)
      plan.request_generation!(inventory.signature)
    end
  end
end
