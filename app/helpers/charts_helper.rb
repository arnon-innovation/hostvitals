# Lines over time, drawn as SVG on the server. app/javascript/charts.js adds the readout under the pointer.
module ChartsHelper
  WRITERS = { ratio: :percent, rate: :rate, number: :decimal }.freeze

  # series: { "Received" => [one value or nil for each of the times], … }, at most two.
  def time_chart(title, history, series, unit:)
    values = series.values.flatten.compact
    render "charts/chart", title:, history:, series:, values:, write: method(WRITERS.fetch(unit)), top: top(values.max, unit)
  end

  # The x of a point is its number, and the y is 0 at the top and 100 at the bottom.
  def line_path(values, top)
    runs(values).map do |run|
      points = run.map { |index, value| "#{index} #{height(value, top)}" }
      # A point alone has no line. This gives it one without length, which shows as a dot.
      points.one? ? "M#{points.first}h0" : "M#{points.join("L")}"
    end.join
  end

  def area_path(values, top)
    runs(values).map { |run| "M#{run.first.first} 100L#{run.map { |index, value| "#{index} #{height(value, top)}" }.join("L")}L#{run.last.first} 100Z" }.join
  end

  def chart_time(time, period, short: false)
    time.in_time_zone.strftime(period.name == "hour" ? "%H:%M" : (short && period.name != "day" ? "%-d %b" : "%-d %b %H:%M"))
  end

  private

  def height(value, top) = (100 - value.fdiv(top) * 100).round(2)

  # The parts between the gaps, as [index, value] pairs.
  def runs(values)
    values.each_with_index.chunk_while { |(before, _), (after, _)| before && after }
      .filter_map { |run| run.map(&:reverse) if run.first.first }
  end

  # The end of the scale: a round number that is not below the highest value, and has a round half.
  def top(highest, unit)
    return 1.0 if unit == :ratio

    size = unit == :rate ? 1024.0**[ Math.log([ highest.to_f, 1 ].max, 1024).floor, 1 ].max : 1.0
    number = highest.to_f / size
    return size if number <= 1

    ten = 10.0**Math.log10(number).floor
    round = ten * [ 1, 2, 4, 6, 8, 10 ].find { |step| number <= step * ten }
    size * (unit == :rate && round > 1000 ? 1024 : round)
  end
end
