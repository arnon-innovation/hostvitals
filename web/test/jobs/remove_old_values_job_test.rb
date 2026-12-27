require "test_helper"
require "fugit"

class RemoveOldValuesJobTest < ActiveJob::TestCase
  test "removes what is older than 30 days, of every server, and nothing else" do
    freeze_time
    servers = [ create_server(fake_agent), create_server(fake_agent) ]
    servers.each do |server|
      [ 90.days, 30.days + 1.second, 30.days, 1.day, 0.days ].each { |age| add_reading server, age.ago }
    end

    RemoveOldValuesJob.perform_now

    servers.each { |server| assert_equal [ 30.days.ago, 1.day.ago, Time.current ], server.readings.order(:read_at).pluck(:read_at) }
  end

  test "removes alerts that ended long ago, and keeps the ones going on" do
    server = create_server(fake_agent)
    ended = { 31.days => 29.days, 40.days => 31.days, 50.days => nil }.map do |start, finish|
      server.alerts.create!(kind: "not_read", started_at: start.ago, ended_at: finish&.ago)
    end

    RemoveOldValuesJob.perform_now

    assert_equal ended.values_at(0, 2), server.alerts.order(:id)
  end

  test "keeps everything the pages show" do
    longest = History::PERIODS.map { |period| period.step * period.count }.max
    assert_operator RemoveOldValuesJob::KEEP, :>=, longest
  end

  test "runs every day" do
    task = Rails.application.config_for(:recurring, env: "production")[:remove_old_values]
    assert_equal "RemoveOldValuesJob", task[:class]
    assert_equal "0 3 * * * UTC", Fugit.parse(task[:schedule]).to_cron_s
  end
end
