require "test_helper"

class HistoryTest < ActiveSupport::TestCase
  NOW = Time.utc(2027, 1, 5, 10, 34, 20)

  setup { @server = create_server(fake_agent, created_at: NOW - 40.days) }

  test "averages each step, and leaves a gap where nothing is known" do
    add_reading @server, NOW - 30.minutes, cpu: { usedRatio: 0.2 }, load: { avg1: 1 }
    add_reading @server, NOW - 29.minutes, cpu: { usedRatio: 0.4 }, load: { avg1: nil }
    add_reading @server, NOW, cpu: { usedRatio: nil }, load: { avg1: 0 }

    day = history("day")
    assert_equal 144, day.times.size
    assert_equal [ Time.utc(2027, 1, 4, 10, 40), Time.utc(2027, 1, 5, 10, 30) ], [ day.from, day.times.last ]
    assert_equal [ nil, nil, nil ], day.averages[:cpu].last(3)
    assert_in_delta 0.3, day.averages[:cpu][-4]
    assert_equal 1, day.averages[:cpu].compact.size
    assert_equal [ 1.0, nil, nil, 0.0 ], day.averages[:load].last(4)
  end

  test "a period holds its first and last reading, and not the ones around it or of another server" do
    History::PERIODS.each do |period|
      first = history(period.name).from
      other = create_server(fake_agent, name: period.name)
      add_reading other, NOW, cpu: { usedRatio: 0.9 }
      [ first - 1.second, first, NOW, NOW + 1.second ].each { |time| add_reading @server, time, cpu: { usedRatio: 0.1 } }

      found = history(period.name)
      assert_equal 2, found.averages[:cpu].compact.size, period.name
      assert_equal [ 0.1, 0.1 ], found.averages[:cpu].values_at(0, -1), period.name
      assert_equal 0.1, found.summaries[:cpu].highest
      Reading.where(server: @server).delete_all
    end
  end

  test "steps begin at midnight where the reader is" do
    Time.use_zone("Asia/Bangkok") do
      assert_equal [ 0, 4, 8, 12, 16, 20 ], history("month").times.map(&:hour).uniq.sort
    end
  end

  test "lists: the highest first, and a list that could not be read is a gap" do
    disk = ->(mount, ratio) { { mount:, usedRatio: ratio } }
    add_reading @server, NOW - 1.minute, disks: [ disk["/", 0.2], disk["/data", 0.6] ]
    add_reading @server, NOW, disks: nil

    disks = history("hour").list(:disks)
    assert_equal [ "/data", "/" ], disks.keys
    assert_equal [ [ nil, 0.6, nil ] ], disks["/data"].map { |values| values.last(3) }
  end

  test "totals: counts through a restart of the server and through a gap" do
    [ [ 9, 1000 ], [ 8, 1500 ], [ 5, 4000 ], [ 4, 300 ], [ 3, nil ], [ 2, 500 ] ].each do |minutes, count|
      add_reading @server, NOW - minutes.minutes, network: [ { interface: "eth0", receiveBytesTotal: count, transmitBytesTotal: nil } ]
    end
    # 3000 before the restart, 300 after it. What came around the unknown value is unknown too.
    assert_equal({ "eth0" => [ 3300.0, nil ] }, history("hour").totals(:network))
  end

  test "disks: at the start, at the end, and the highest" do
    [ [ 3, 100, 0.1 ], [ 2, 900, 0.9 ], [ 1, 400, 0.4 ], [ 0, nil, nil ] ].each do |minutes, used, ratio|
      add_reading @server, NOW - minutes.minutes, disks: [ { mount: "/", totalBytes: 1000, usedBytes: used, usedRatio: ratio } ]
    end
    assert_equal [ History::Disk.new("/", 1000.0, 100.0, 400.0, 0.9) ], history("hour").disks
  end

  test "coverage counts minutes, and only since the server was added" do
    3.times { |index| add_reading @server, NOW - index.minutes }
    add_reading @server, NOW - 1.second
    assert_equal [ 3, 59 ], history("hour").coverage

    @server.update_columns(created_at: NOW - 3.minutes)
    assert_equal [ 3, 3 ], history("hour").coverage
  end

  test "without readings everything is unknown" do
    empty = history("week")
    assert_equal [ nil ], empty.averages[:cpu].uniq
    assert_nil empty.summaries[:cpu].average
    assert_equal [ {}, {}, [] ], [ empty.list(:io), empty.totals(:io), empty.disks ]
    assert_equal 0, empty.coverage.first
  end

  private

  def history(name) = History.new(@server, History::PERIODS.find { |period| period.name == name }, now: NOW)
end
