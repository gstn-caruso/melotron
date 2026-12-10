class ImportCommercialPostersJob < ApplicationJob
  def perform(source_key)
    source = MediaSource.new
    CommercialPosters.new(source).import if source.key == source_key
  end
end
