require "test_helper"
require "fugit"

class ReadServersJobTest < ActiveJob::TestCase
  test "one broken server does not stop the others" do
    good = [ fake_agent, fake_agent ]
    servers = [ create_server(good[0]), create_server(fake_agent("/v1/snapshot" => ->(socket) { socket.close })), create_server(good[1]) ]

    perform_enqueued_jobs { ReadServersJob.perform_later }

    assert_equal [ 1, 0, 1 ], servers.map { |server| server.readings.count }
    assert_equal [ nil, "unreachable", nil ], servers.map { |server| server.reload.problem }
  end

  test "a server that was removed meanwhile is skipped" do
    assert_nothing_raised { ReadServerJob.perform_now(0) }
  end

  test "Solid Queue keeps one waiting job for each server" do
    2.times { SolidQueue::Job.enqueue_all([ ReadServerJob.new(1), ReadServerJob.new(2) ]) }
    assert_equal 2, SolidQueue::Job.count
  end

  test "runs every minute" do
    tasks = Rails.application.config_for(:recurring, env: "production")
    assert_equal "ReadServersJob", tasks.dig(:read_servers, :class)
    assert_equal "* * * * *", Fugit.parse(tasks.dig(:read_servers, :schedule)).to_cron_s
  end
end
