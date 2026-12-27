class WeeklyEdition < ApplicationRecord
  RETRY_INTERVAL = 15.minutes

  belongs_to :profile

  scope :awaiting_generation, -> {
    where("json_array_length(shelves) = 0").where(requested_at: ..RETRY_INTERVAL.ago)
  }

  def request_generation
    with_lock do
      return if shelves.present? || requested_at&.after?(RETRY_INTERVAL.ago)

      update!(requested_at: Time.current)
    end
    GenerateWeeklyEditionJob.perform_later(id)
  rescue SolidQueue::Job::EnqueueError => error
    Rails.logger.warn("Selección semanal: no se pudo encolar la solicitud (#{error.class})")
    false
  end
end
