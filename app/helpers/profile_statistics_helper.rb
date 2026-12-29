module ProfileStatisticsHelper
  def consumption_time(milliseconds)
    return t("statistics.no_data") unless milliseconds
    seconds = milliseconds / 1000
    hours, remainder = seconds.divmod(3600)
    minutes, seconds = remainder.divmod(60)
    t("statistics.duration", hours: hours, minutes: minutes, seconds: seconds)
  end
end
