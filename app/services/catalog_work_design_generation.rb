class CatalogWorkDesignGeneration
  def initialize(design, model: CatalogWorkDesignModel.new, renderer: nil, store: CatalogWorkDesignArtifact.new,
    pilot: CatalogWorkDesign.pilot)
    @design, @model, @store, @pilot = design, model, store, pilot
    @renderer = renderer || ->(**args) { CatalogCoverRenderer.new(**args).render }
  end

  def call(token)
    return false unless @design.claim(token)
    input = @design.current_input
    return fail_with(token, "stale") unless input && input.signature == @design.input_signature
    unless @model.enabled? && @pilot.size <= CatalogWorkDesign::MAX_PILOT && @pilot.include?(input.reference)
      return @design.finish(token, generation_state: "disabled", generation_error: nil)
    end
    response = @model.generate(reference: input.reference, locale: input.locale, inventory: input.inventory)
    result = CatalogWorkDesignInput.normalize(response)
    return fail_with(token, "invalid_response") unless result

    latest = @design.current_input
    return fail_with(token, "stale") unless latest && latest.signature == @design.input_signature

    # No agent-controlled title, path, markup, or arbitrary image prompt.
    artifact = @renderer.call(title: input.title, year: input.year, kind: input.kind, reference: input.reference, spec: result.fetch("cover"))
    digest = @store.store(artifact, kind: input.kind)
    @design.finish(token, generation_state: "completed", generation_error: nil,
      published_identity_digest: input.identity_digest, published_signature: @design.input_signature,
      published_payload: result, published_model: CatalogWorkDesignModel::MODEL, artifact_digest: digest, generated_at: Time.current)
  rescue CatalogWorkDesignModel::Unavailable
    fail_with(token, "unavailable")
  rescue CatalogWorkDesignArtifact::Invalid
    fail_with(token, "artifact")
  rescue StandardError => error
    # Only known renderer errors are converted into a bounded state; unexpected
    # exceptions must surface rather than being reported as a successful call.
    if defined?(CatalogCoverRenderer) && (error.is_a?(CatalogCoverRenderer::Invalid) || error.is_a?(CatalogCoverRenderer::Unavailable))
      fail_with(token, "artifact")
    else
      fail_with(token, "unexpected")
      raise
    end
  end

  private

  def fail_with(token, reason)
    @design.finish(token, generation_state: "failed", generation_error: reason)
    false
  end
end
