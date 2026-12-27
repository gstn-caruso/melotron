class GenerateWeeklyEditionJob < ApplicationJob
  limits_concurrency key: ->(edition_id) { edition_id }, duration: 1.hour, on_conflict: :discard

  def perform(edition_id)
    edition = WeeklyEdition.find_by(id: edition_id)
    return unless edition && edition.source_key == MediaSource.new.key && edition.shelves.empty?

    shelves = I18n.with_locale(edition.locale) do
      WeeklyCuration.new(edition.profile, MediaSource.new, week: edition.week).generate
    end
    edition.update!(shelves: shelves) if shelves.present?
  rescue WeeklyCuration::Unavailable => error
    Rails.logger.info("Selección semanal: #{error.message}")
  end
end
