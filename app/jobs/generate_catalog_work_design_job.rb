class GenerateCatalogWorkDesignJob < ApplicationJob
  limits_concurrency key: ->(_design_id, _token) { "sol-work-editorial" }, duration: 10.minutes, on_conflict: :block

  def perform(design_id, token)
    design = CatalogWorkDesign.find_by(id: design_id, source_key: MediaSource.new.key)
    CatalogWorkDesignGeneration.new(design).call(token) if design
  end
end
