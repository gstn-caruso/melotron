class RefreshScreenResearchJob < ApplicationJob
  limits_concurrency key: ->(_source_key, reference) { "public-screen-research:#{reference}" }, duration: 10.minutes, on_conflict: :discard

  def perform(source_key, reference)
    return if CatalogEntityResearchModel.enabled?
    return unless MediaSource.new.key == source_key

    model = ScreenResearchModel.new
    return unless model.allows?(reference)
    input = ScreenResearchInput.find(source_key, reference)
    return unless input
    signature = input.signature
    model = ScreenResearchModel.new(source_key: source_key, expected_signature: signature)
    PublicWorkResearch.refresh(kind: input.kind, seed_id: input.seed_id, model: model, signature: signature)
  end
end
