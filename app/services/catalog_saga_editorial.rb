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

    input = CatalogSagaEditorialInput.new(@saga)
    return fail_with(token, "stale") unless input.signature == @saga.input_signature
    return publish(token, generation_state: "disabled", generation_error: nil) unless @model.enabled?
    return fail_with(token, "too_large") unless input.supported?

    response = @model.generate(prompt: input.prompt, schema: CatalogSagaEditorialInput.schema, seed: @saga.id)
    result = input.normalize(response)
    return fail_with(token, "invalid_response") unless result

    publish(token, result.merge(generation_state: "completed", generation_error: nil, generated_at: Time.current))
  rescue CodexSagaModel::Unavailable
    fail_with(token, "unavailable")
  end

  private

  def publish(token, attributes)
    accepted = @saga.finish_generation(token, attributes)
    CatalogBackgroundRequests.notify(@saga) if accepted
    accepted
  end

  def fail_with(token, error)
    @saga.finish_generation(token, generation_state: "failed", generation_error: error)
  end
end
