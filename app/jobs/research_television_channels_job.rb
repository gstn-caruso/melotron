class ResearchTelevisionChannelsJob < ApplicationJob
  queue_as :catalog_research
  limits_concurrency key: "television-research", duration: 10.minutes, on_conflict: :discard

  def perform(country: nil)
    return unless TelevisionResearchModel.enabled?
    TelevisionResearchSchedule.new.tick(country: country)
  end
end
