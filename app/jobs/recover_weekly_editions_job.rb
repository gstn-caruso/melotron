class RecoverWeeklyEditionsJob < ApplicationJob
  def perform
    source = MediaSource.new
    return unless source.configured? && WeeklyCuration.model.present?

    WeeklyEdition.awaiting_generation.where(source_key: source.key, week: Date.current.beginning_of_week)
      .find_each(&:request_generation)
  end
end
