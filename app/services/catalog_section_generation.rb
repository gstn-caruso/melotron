class CatalogSectionGeneration
  def initialize(plan, model: CatalogSectionDesignModel.new)
    @plan = plan
    @model = model
  end

  def generate(token)
    return unless @plan.claim(token)

    return @plan.finish(token, state: "disabled", failure: nil) unless @model.enabled?
    inventory = current_inventory
    return @plan.finish(token, state: "failed", failure: "stale") if inventory.empty? || inventory.signature != @plan.request_signature

    contract = MelotronCodexSaga::SectionProtocol
    contract.request(inventory.data)
    response = @model.generate(inventory.data)
    result = contract.validate_result(inventory.data, response)
    @plan.publish(token, inventory.signature, result) { current_inventory.signature }
  rescue CatalogSectionDesignModel::Unavailable
    @plan.finish(token, state: "failed", failure: "unavailable")
  end

  private

  def current_inventory
    CatalogSectionInventory.new(source_key: @plan.source_key, surface: @plan.surface, locale: @plan.locale, period: @plan.period)
  end
end
