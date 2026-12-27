module AlertsHelper
  # In an email the time zone of the reader is not known.
  def utc(time) = time.utc.strftime("%-d %b %Y %H:%M UTC")

  def alert_percent(ratio) = number_to_percentage(ratio * 100, precision: 0)
end
