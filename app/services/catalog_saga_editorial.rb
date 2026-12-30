class CatalogSagaEditorial
  def self.model
    # The saga editor uses only the explicitly authorized Codex bridge.
    CodexSagaModel.new
  end

  def initialize(saga, model: self.class.model)
    @saga = saga
    @model = model
  end

  def generate(token)
    return unless @saga.claim_generation(token)

    input = CatalogDescriptionsPolicy.for_signature(@saga, @saga.input_signature)
    return fail_with(token, "stale") unless input
    return @saga.finish_generation(token, generation_state: "disabled", generation_error: nil) unless @model.enabled?
    return fail_with(token, "too_large") unless input.supported?

    response = if input.is_a?(CatalogSagaContextInput)
      @model.generate_context(reference: CatalogDescriptionsPolicy.saga_reference(@saga), inventory: input.inventory)
    else
      @model.generate(prompt: input.prompt, schema: CatalogSagaEditorialInput.schema, seed: @saga.id)
    end
    result = input.normalize(response)
    return fail_with(token, "invalid_response") unless result

    publish(token, result.except(:series_overviews).merge(generation_state: "completed", generation_error: nil, generated_at: Time.current),
      series_overviews: result[:series_overviews])
  rescue CodexSagaModel::Unavailable
    fail_with(token, "unavailable")
  end

  private

  def publish(token, attributes, series_overviews:)
    accepted = @saga.finish_generation(token, attributes, series_overviews: series_overviews)
    CatalogBackgroundRequests.notify(@saga) if accepted
    accepted
  end

  def fail_with(token, error)
    @saga.finish_generation(token, generation_state: "failed", generation_error: error)
  end
end
