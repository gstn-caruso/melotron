# Common screen duration, using only a validated positive number of minutes.
class ScreenDurationLabel
  def self.for(minutes)
    return unless minutes.is_a?(Integer) && minutes.positive?

    hours, remainder = minutes.divmod(60)
    parts = []
    parts << I18n.t("screen_details.duration_hours", count: hours) if hours.positive?
    parts << I18n.t("screen_details.duration_minutes", count: remainder) if remainder.positive?
    parts.join(" ")
  end
end
