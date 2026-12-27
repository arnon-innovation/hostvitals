require "test_helper"

class AlertTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  setup do
    @agent = fake_agent
    @server = create_server(@agent)
  end

  test "one email when a server cannot be read three times in a row, and one when it can be read again" do
    good = break_agent
    assert_empty read(2)
    assert_equal [ "web-1 cannot be read" ], read
    assert_empty read(5)

    @agent.answers["/v1/snapshot"] = good
    assert_equal [ "web-1 can be read again" ], read
    assert_empty read(3)
    assert_equal [ [ "not_read", false ] ], @server.alerts.map { |alert| [ alert.kind, alert.ended_at.nil? ] }
  end

  test "failures that are not in a row send nothing" do
    3.times do
      good = break_agent
      assert_empty read(2)
      @agent.answers["/v1/snapshot"] = good
      assert_empty read
    end
    assert_empty @server.alerts
  end

  test "every new event sends its own emails" do
    2.times do
      good = break_agent
      assert_equal 1, read(4).size
      @agent.answers["/v1/snapshot"] = good
      assert_equal 1, read(2).size
    end
    assert_equal 2, @server.alerts.count
  end

  test "one email when a disk reaches 80 percent, and one when it has space again" do
    assert_empty read_disks("/" => 0.7999)
    assert_equal [ "web-1: the disk / is almost full" ], read_disks("/" => 0.8)
    assert_empty read_disks("/" => 0.95)
    [ 0.79, 0.81, 0.75, 0.8 ].each { |ratio| assert_empty read_disks("/" => ratio), "around the limit" }
    assert_equal [ "web-1: the disk / has space again" ], read_disks("/" => 0.7499)
    assert_empty read_disks("/" => 0.79)
    assert_equal [ "web-1: the disk / is almost full" ], read_disks("/" => 0.8)
  end

  test "each disk has its own alert" do
    read_disks("/" => 0.9, "/data" => 0.1)
    assert_equal [ "web-1: the disk /data is almost full" ], read_disks("/" => 0.9, "/data" => 0.9)
    assert_equal [ "web-1: the disk / has space again" ], read_disks("/" => 0.1, "/data" => 0.9)
    assert_equal [ "web-1: the disk /data is gone" ], read_disks("/" => 0.1)
  end

  test "what is not known starts and ends nothing" do
    assert_empty read_disks("/" => nil)
    read_disks("/" => 0.9)
    assert_empty read_disks("/" => nil)
    @agent.answers["/v1/snapshot"] = FakeAgent.example("/v1/snapshot").merge("disks" => nil)
    assert_empty read
    assert_equal 1, @server.alerts.current.count
  end

  test "a full disk stays one event while the server cannot be read" do
    read_disks("/" => 0.9)
    good = break_agent
    assert_equal [ "web-1 cannot be read" ], read(3)
    @agent.answers["/v1/snapshot"] = good
    assert_equal [ "web-1 can be read again" ], read
  end

  test "a disk that is full when the server is added" do
    @agent.answers["/v1/snapshot"] = snapshot("/" => 0.85)
    server = create_account(email: "bob@example.com").servers.new(name: "new", url: @agent.url, token: FakeAgent::TOKEN)
    assert_equal([ "new: the disk / is almost full" ], subjects { assert server.connect_and_save })
  end

  test "the emails go to the owner only, with the facts and without the token" do
    create_account(email: "bob@example.com")
    @agent.answers["/v1/snapshot"] = snapshot("/" => 0.853)
    disk = emails { @server.read }.sole
    assert_equal [ [ "ann@example.com" ], [ Devise.mailer_sender ] ], [ disk.to, disk.from ]
    [ "85.3% full", "97.8 GiB", "reaches 80%", "below 75%", "https://example.com/dashboard?server=#{@server.id}".sub("https", "http") ].each do |text|
      assert_includes disk.body.to_s, text
    end

    @agent.answers["/v1/snapshot"] = [ 401, {} ]
    unread = emails { 3.times { @server.read } }.sole.body.to_s
    [ I18n.t("agent_problems.token"), @server.url, "3 times in a row" ].each { |text| assert_includes unread, text }
    ActionMailer::Base.deliveries.each { |mail| assert_no_match FakeAgent::TOKEN, mail.to_s }
  end

  test "the name of a disk cannot add lines to an email" do
    @agent.answers["/v1/snapshot"] = snapshot("/a\r\nBcc: eve@example.com\r\n\r\nPay now" => 0.9)
    mail = emails { @server.read }.sole
    assert_equal [ "ann@example.com" ], mail.destinations
    assert_includes mail.body.to_s.lines.first, "/a Bcc: eve@example.com Pay now"
  end

  test "an email that the mail server does not take is tried again, and the event stays one" do
    ActionMailer::Base.add_delivery_method :broken, Class.new { def initialize(_) = nil; def deliver!(_) = raise(Errno::ECONNREFUSED) }
    AlertMailer.delivery_method = :broken
    @agent.answers["/v1/snapshot"] = snapshot("/" => 0.9)
    @server.read
    assert_nothing_raised { perform_enqueued_jobs(only: SendEmailJob, at: Time.current) }
    assert_enqueued_jobs 1, only: SendEmailJob
    @server.read
    assert_enqueued_jobs 1, only: SendEmailJob
  ensure
    AlertMailer.delivery_method = :test
  end

  test "no email about a server that was removed meanwhile" do
    @agent.answers["/v1/snapshot"] = snapshot("/" => 0.9)
    @server.read
    @server.destroy!
    assert_empty Alert.all
    assert_no_emails { perform_enqueued_jobs }
  end

  private

  def emails(&)
    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs(&)
    ActionMailer::Base.deliveries.dup
  end

  def subjects(&) = emails(&).map(&:subject)
  def read(times = 1) = subjects { times.times { @server.read } }

  def read_disks(ratios)
    @agent.answers["/v1/snapshot"] = snapshot(ratios)
    read
  end

  def snapshot(ratios)
    example = FakeAgent.example("/v1/snapshot")
    example.merge("disks" => ratios.map { |mount, ratio| example["disks"].first.merge("mount" => mount, "usedRatio" => ratio) })
  end

  # Returns the good answer.
  def break_agent
    @agent.answers["/v1/snapshot"].tap { @agent.answers["/v1/snapshot"] = [ 500, {} ] }
  end
end

# With the queue of the real app.
class AlertQueueTest < ActiveSupport::TestCase
  setup do
    @adapter = SendEmailJob.queue_adapter
    SendEmailJob.queue_adapter = :solid_queue
  end

  teardown { SendEmailJob.queue_adapter = @adapter }

  test "the event and its email are saved together or not at all" do
    server = create_server(fake_agent, failed_reads: 3, problem: "timeout")
    counts = -> { [ Alert.count, SolidQueue::Job.count ] }

    Alert.transaction(requires_new: true) do
      Alert.after_failure(server)
      assert_equal [ 1, 1 ], counts.call
      raise ActiveRecord::Rollback
    end
    assert_equal [ 0, 0 ], counts.call

    Alert.after_failure(server)
    assert_equal [ 1, 1 ], counts.call
  end
end
