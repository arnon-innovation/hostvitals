# The readings of one server over a period, averaged in equal steps for the charts and added up for the report.
#
# A step without a value stays nil, so that a chart shows a gap and never a zero.
class History
  Period = Data.define(:name, :label, :step, :count)
  PERIODS = [
    Period.new("hour", "Last hour", 1.minute, 60),
    Period.new("day", "Last 24 hours", 10.minutes, 144),
    Period.new("week", "Last 7 days", 1.hour, 168),
    Period.new("month", "Last 30 days", 4.hours, 180)
  ].freeze

  VALUES = { cpu: "cpu,usedRatio", memory: "memory,usedRatio", load: "load,avg1" }.freeze
  # Which field names a row of each list, and which fields its charts show.
  LISTS = {
    disks: [ "mount", %w[usedRatio] ],
    network: [ "interface", %w[receiveBytesPerSecond transmitBytesPerSecond] ],
    io: [ "device", %w[readBytesPerSecond writeBytesPerSecond] ]
  }.freeze
  TOTALS = {
    network: %w[receiveBytesTotal transmitBytesTotal],
    io: %w[readBytesTotal writeBytesTotal]
  }.freeze

  Summary = Data.define(:average, :lowest, :highest)
  Disk = Data.define(:name, :size, :used_first, :used_last, :highest)

  attr_reader :server, :period, :times, :now

  def initialize(server, period, now: Time.current)
    @server = server
    @period = period
    @now = now
    @midnight = now.in_time_zone.beginning_of_day
    last = @midnight + ((now - @midnight) / period.step).floor * period.step
    @times = Array.new(period.count) { |index| last - (period.count - 1 - index) * period.step }
  end

  def from = times.first

  # { cpu: [0.1, nil, 0.2, …], … } with one value for each of the times.
  def averages
    @averages ||= begin
      columns = VALUES.map { |name, path| "avg(#{number(path)}) AS #{name}" }.join(", ")
      steps = rows("SELECT #{step} AS step, #{columns} FROM readings WHERE #{here} GROUP BY 1").index_by { |row| row["step"] }
      VALUES.keys.index_with { |name| times.map { |time| steps.dig(time.to_i, name.to_s) } }
    end
  end

  # { "eth0" => [[values of the first field], [values of the second]], … }, with the highest averages first.
  def list(group)
    name, fields = LISTS.fetch(group)
    columns = fields.map { |field| "avg((item ->> '#{field}')::float8) AS \"#{field}\"" }.join(", ")
    found = rows("SELECT #{step} AS step, #{item_name(name)} AS name, #{columns} FROM #{items(group)} GROUP BY 1, 2")
    found.group_by { |row| row["name"] }.transform_values do |own|
      steps = own.index_by { |row| row["step"] }
      fields.map { |field| times.map { |time| steps.dig(time.to_i, field) } }
    end.sort_by { |label, values| [ -(values.flatten.compact.then { |all| all.sum / [ all.size, 1 ].max }), label ] }.to_h
  end

  def summaries
    @summaries ||= begin
      columns = VALUES.flat_map { |name, path| %w[avg min max].map { |function| "#{function}(#{number(path)}) AS #{name}_#{function}" } }
      row = rows("SELECT #{columns.join(", ")} FROM readings WHERE #{here}").first
      VALUES.keys.index_with { |name| Summary.new(*row.values_at("#{name}_avg", "#{name}_min", "#{name}_max")) }
    end
  end

  def disks
    known = "FILTER (WHERE item ->> 'usedBytes' IS NOT NULL)"
    rows(<<~SQL).map { |row| Disk.new(*row.values_at("name", "size", "used_first", "used_last", "highest")) }
      SELECT #{item_name("mount")} AS name,
             (array_agg((item ->> 'totalBytes')::float8 ORDER BY read_at DESC))[1] AS size,
             (array_agg((item ->> 'usedBytes')::float8 ORDER BY read_at) #{known})[1] AS used_first,
             (array_agg((item ->> 'usedBytes')::float8 ORDER BY read_at DESC) #{known})[1] AS used_last,
             max((item ->> 'usedRatio')::float8) AS highest
      FROM #{items(:disks)} GROUP BY 1 ORDER BY 1
    SQL
  end

  # { "eth0" => [bytes received, bytes sent], … }. The counters of the agent start again at zero when its server restarts.
  def totals(group)
    name, = LISTS.fetch(group)
    fields = TOTALS.fetch(group)
    before = fields.map { |field| "(item ->> '#{field}')::float8 AS \"#{field}\", lag((item ->> '#{field}')::float8) OVER (PARTITION BY #{item_name(name)} ORDER BY read_at) AS \"before_#{field}\"" }
    sums = fields.map { |field| "sum(CASE WHEN \"#{field}\" >= \"before_#{field}\" THEN \"#{field}\" - \"before_#{field}\" WHEN \"before_#{field}\" IS NOT NULL THEN \"#{field}\" END) AS \"#{field}\"" }
    rows(<<~SQL).to_h { |row| [ row["name"], row.values_at(*fields) ] }
      SELECT name, #{sums.join(", ")}
      FROM (SELECT #{item_name(name)} AS name, #{before.join(", ")} FROM #{items(group)}) counters
      GROUP BY 1 ORDER BY 1
    SQL
  end

  # Minutes with a reading, and minutes since the period or the server began.
  def coverage
    read = rows("SELECT count(DISTINCT date_trunc('minute', read_at)) AS minutes FROM readings WHERE #{here}").first["minutes"]
    expected = [ ((now - [ from, server.created_at ].max) / 1.minute).floor, 1 ].max
    [ [ read, expected ].min, expected ]
  end

  private

  # Every name in these pieces of SQL comes from the constants above. Values go in through "rows".
  def step = "extract(epoch FROM date_bin(make_interval(secs => :step), read_at, CAST(:midnight AS timestamp)))::bigint"
  def here = "server_id = :server AND read_at >= :from AND read_at <= :now"
  def number(path) = "(snapshot #>> '{#{path}}')::float8"
  def item_name(field) = "coalesce(item ->> '#{field}', 'unknown')"

  # One row for each thing in the lists. A list the agent could not read is null.
  # As a query of its own, it keeps PostgreSQL from sorting the whole snapshots on disk.
  def items(group)
    "(SELECT read_at, jsonb_array_elements(CASE jsonb_typeof(snapshot -> '#{group}') WHEN 'array' THEN snapshot -> '#{group}' ELSE '[]' END) AS item " \
      "FROM readings WHERE #{here}) items"
  end

  def rows(sql)
    values = { step: period.step.to_i, midnight: @midnight, server: server.id, from:, now: }
    Reading.connection.select_all(Reading.sanitize_sql([ sql, values ]), "History").to_a
  end
end
