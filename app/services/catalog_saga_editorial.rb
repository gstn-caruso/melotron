class CatalogSagaEditorial
  def self.model
    # No implicit network attempt: use only a specifically configured local model.
    name = ENV.fetch("MELOTRON_SAGA_MODEL", ENV.fetch("MELOTRON_OLLAMA_MODEL", "")).strip
    LocalWeeklyModel.new(name: name)
  end

  def initialize(saga, model: self.class.model)
    @saga = saga
    @model = model
  end

  def generate(token)
    return unless @saga.claim_generation(token)

    input = CatalogSagaEditorialInput.new(@saga)
    return fail_with(token, "stale") unless input.signature == @saga.input_signature
    return @saga.finish_generation(token, generation_state: "disabled", generation_error: nil) unless @model.enabled?
    return fail_with(token, "too_large") unless input.supported?

    response = @model.generate(prompt: input.prompt, schema: CatalogSagaEditorialInput.schema, seed: @saga.id)
    result = input.normalize(response)
    return fail_with(token, "invalid_response") unless result

    @saga.finish_generation(token, result.merge(generation_state: "completed", generation_error: nil, generated_at: Time.current))
  rescue LocalWeeklyModel::Unavailable
    fail_with(token, "unavailable")
  end

  private

  def fail_with(token, error)
    @saga.finish_generation(token, generation_state: "failed", generation_error: error)
  end
end
