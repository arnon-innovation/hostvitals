# Writes the values of an agent for people. What the agent does not know is nil, and is never shown as 0.
module ValuesHelper
  NO_DATA = "No data".freeze

  def percent(ratio) = ratio ? number_to_percentage(ratio * 100, precision: 1) : NO_DATA
  def bytes(count) = count ? number_to_human_size(count) : NO_DATA
  def rate(count) = count ? "#{number_to_human_size(count)}/s" : NO_DATA
  def decimal(number) = number ? number_with_precision(number, precision: 2) : NO_DATA
  def text(value) = value.presence || NO_DATA

  def uptime(seconds)
    return NO_DATA unless seconds

    minutes = seconds.to_i / 60
    parts = { "day" => minutes / 1440, "hour" => minutes / 60 % 24, "minute" => minutes % 60 }.reject { |_, count| count.zero? }
    parts.empty? ? "less than a minute" : parts.map { |unit, count| pluralize(count, unit) }.first(2).join(" ")
  end

  # The value next to a bar is what a screen reader reads.
  def bar(ratio, full: false)
    return unless ratio

    width = "#{(ratio.clamp(0, 1) * 100).round(1)}%"
    tag.svg(class: [ "bar", full: ], aria: { hidden: true }) do
      tag.rect(class: "track", width: "100%", height: "100%", rx: 4) + tag.rect(class: "fill", width:, height: "100%", rx: 4)
    end
  end

  def day_and_time(time) = time_tag(time, time.in_time_zone.strftime("%-d %b %Y %H:%M"))

  def share(part, whole) = part && whole&.positive? ? part.fdiv(whole) : nil
end
