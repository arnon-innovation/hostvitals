require "test_helper"

class ValuesHelperTest < ActionView::TestCase
  include ChartsHelper

  test "what is not known is never a number" do
    assert_equal [ "No data" ], [ percent(nil), bytes(nil), rate(nil), decimal(nil), text(nil), text(""), uptime(nil) ].uniq
    assert_nil bar(nil)
    assert_nil share(1, 0)
    assert_nil share(nil, 1)
  end

  test "zero is a value" do
    assert_equal [ "0.0%", "0 B", "0 B/s", "0.00" ], [ percent(0), bytes(0), rate(0), decimal(0) ]
  end

  test "writes values" do
    assert_equal [ "23.5%", "1.5 KiB", "7.75 GiB", "2 MiB/s" ], [ percent(0.2345), bytes(1536), bytes(7.75 * 1024**3), rate(2.0 * 1024**2) ]
    assert_equal [ "less than a minute", "5 minutes", "1 hour 1 minute", "3 days 9 hours" ], [ 59, 300, 3660, 3 * 86_400 + 9 * 3600 + 120 ].map { uptime(it) }
  end

  test "a line has gaps where nothing is known" do
    assert_equal "M1 50.0L2 0.0M4 100.0h0", line_path([ nil, 0.5, 1.0, nil, 0.0 ], 1.0)
    assert_equal "M0 100L0 50.0L1 0.0L1 100Z", area_path([ 0.5, 1.0, nil ], 1.0)
    assert_equal "", line_path([ nil, nil ], 1.0)
  end

  test "a scale ends at a round number that holds the highest value" do
    assert_equal 1.0, top(0.01, :ratio)
    assert_equal [ 1.0, 1.0, 2.0, 4.0, 40.0 ], [ 0, 0.3, 1.2, 4, 33 ].map { top(it, :number) }
    assert_equal [ 1024.0, 1024.0, 2048.0, 40.0 * 1024**2, 1024.0**3 ], [ 0, 90, 1500, 33.0 * 1024**2, 1000.5 * 1024**2 ].map { top(it, :rate) }
    [ 1, 7, 999, 1023, 1024, 1025, 5_000, 1_048_575, 987_654_321 ].each { |value| assert_operator top(value, :rate), :>=, value }
  end
end
