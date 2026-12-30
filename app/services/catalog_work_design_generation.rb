class CatalogWorkDesignGeneration
  def initialize(design, model: CatalogWorkDesignModel.new, renderer: nil, store: CatalogWorkDesignArtifact.new,
    pilot: CatalogWorkDesign.pilot, poster_artwork: CatalogPosterArtwork.new, background_enabled: ENV["MELOTRON_CATALOG_BACKGROUND_ENABLED"] == "1")
    @design, @model, @store, @pilot, @poster_artwork = design, model, store, pilot, poster_artwork
    @background_enabled = background_enabled
    @renderer = renderer || ->(**args) { CatalogCoverRenderer.new(**args).render }
  end

  def call(token)
    return false unless @design.claim(token)
    input = @design.current_input
    return fail_with(token, "stale") unless input && input.signature == @design.input_signature
    unless @model.enabled? && @pilot.size <= CatalogWorkDesign::MAX_PILOT && @pilot.include?(input.reference)
      return @design.finish(token, generation_state: "disabled", generation_error: nil)
    end
    return @design.finish(token, generation_state: "disabled", generation_error: nil) if input.poster_snapshot && !@background_enabled
    return @design.invalidate_poster_snapshot(token, input.poster_snapshot) unless poster_current?(input)
    response = @model.generate(reference: input.reference, locale: input.locale, inventory: input.inventory)
    return @design.invalidate_poster_snapshot(token, input.poster_snapshot) unless poster_current?(input)
    result = CatalogWorkDesignInput.normalize(response)
    return fail_with(token, "invalid_response") unless result
    if input.poster_snapshot
      return fail_with(token, "invalid_response") unless result.dig("background", "palette") == input.poster_snapshot["palette"]
      unless CatalogBackgroundStyle.templates_for(input.entry).include?(result.dig("background", "template"))
        result.fetch("background")["template"] = "neutral"
      end
    elsif result.key?("background")
      return fail_with(token, "invalid_response")
    end

    @design.reload
    return false unless @design.request_token == token && @design.generation_state == "running"
    latest = @design.current_input
    return fail_with(token, "stale") unless latest && latest.signature == @design.input_signature

    # A background update must not replace a previous valid generated cover.
    # A new plan can produce both outputs from the same model call.
    prior = @design.reload
    preserve = input.poster_snapshot && prior.publication_valid?(input) &&
      @store.path(prior.artifact_digest, kind: input.kind)
    if preserve
      result["cover"] = prior.published_payload.fetch("cover")
      result["overview_variant"] = prior.published_payload.fetch("overview_variant")
      digest = prior.artifact_digest
    else
      artifact = @renderer.call(title: input.title, year: input.year, kind: input.kind, reference: input.reference, spec: result.fetch("cover"))
      digest = @store.store(artifact, kind: input.kind)
    end
    if input.poster_snapshot
      result.fetch("background")["poster_digest"] = input.poster_snapshot.fetch("digest")
      result.fetch("background")["poster_identity"] = input.poster_snapshot.fetch("identity")
      return @design.invalidate_poster_snapshot(token, input.poster_snapshot) unless poster_current?(input)
    elsif prior.publication_valid?(input)
      previous = CatalogWorkDesignInput.new(input.entry, locale: input.locale, poster_snapshot: prior.poster_snapshot)
      style = CatalogBackgroundStyle.from_payload(prior.published_payload, poster: previous.poster_snapshot,
        templates: CatalogBackgroundStyle.templates_for(input.entry))
      result["background"] = prior.published_payload.fetch("background").merge("template" => style.template) if style
    end
    @design.finish(token, generation_state: "completed", generation_error: nil,
      published_identity_digest: input.identity_digest, published_signature: @design.input_signature,
      published_payload: result, published_model: CatalogWorkDesignModel::MODEL, artifact_digest: digest, generated_at: Time.current)
  rescue CatalogWorkDesignModel::Unavailable
    fail_with(token, "unavailable", input: input)
  rescue CatalogWorkDesignArtifact::Invalid
    fail_with(token, "artifact", input: input)
  rescue StandardError => error
    # Only known renderer errors are converted into a bounded state; unexpected
    # exceptions must surface rather than being reported as a successful call.
    if defined?(CatalogCoverRenderer) && (error.is_a?(CatalogCoverRenderer::Invalid) || error.is_a?(CatalogCoverRenderer::Unavailable))
      fail_with(token, "artifact", input: input)
    else
      fail_with(token, "unexpected", input: input)
      raise
    end
  end

  private

  def poster_current?(input)
    !input.poster_snapshot || @poster_artwork.fingerprint(input.entry) == input.poster_snapshot.slice("reference", "digest")
  end

  def fail_with(token, reason, input: nil)
    if input&.poster_snapshot && !poster_current?(input)
      return @design.invalidate_poster_snapshot(token, input.poster_snapshot)
    end

    @design.finish(token, generation_state: "failed", generation_error: reason)
    false
  end
end
