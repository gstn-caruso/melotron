class WeeklyEdition < ApplicationRecord
  belongs_to :profile

  def request_generation
    with_lock do
      return if shelves.present? || requested_at&.after?(15.minutes.ago)

      update!(requested_at: Time.current)
    end
    GenerateWeeklyEditionJob.perform_later(id)
  end
end
