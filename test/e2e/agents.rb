require "test_helper"

# Run by test/e2e.sh, with the real agent in AGENT and one mock agent for each name in SCENARIOS.
class AgentsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  AGENT = ENV.fetch("AGENT")
  MOCKS = ENV.fetch("SCENARIOS").split.each_with_index.to_h { |name, index| [ name, "http://127.0.0.1:#{9601 + index}" ] }

  setup { @running = [] }
  teardown { @running.dup.each { |agent| stop(agent) } }

  test "mock agent: every scenario ends as a reading or as a problem" do
    problems = { "rate-limited" => "busy", "internal-error" => "agent_failed", "hang" => "timeout", "disconnect" => "unreachable" }
    servers = MOCKS.to_h { |name, url| [ name, add(name, url, "mock-token") ] }

    perform_enqueued_jobs { ReadServersJob.perform_later }

    servers.each do |name, server|
      problem = problems[name]
      if problem
        assert_equal [ problem, 0 ], [ server.reload.problem, server.readings.count ], name
      else
        assert_equal [ nil, 1 ], [ server.reload.problem, server.readings.count ], name
      end
    end
    snapshot = ->(name) { servers[name].readings.sole.snapshot }
    assert_equal FakeAgent.example("/v1/snapshot").except("collectedAt"), snapshot["normal"].except("collectedAt")
    assert_equal snapshot["normal"].except("collectedAt"), snapshot["unknown-fields"].except("collectedAt")
    assert_nil snapshot["starting"]["cpu"].fetch("usedRatio")
    assert_nil snapshot["missing-values"]["disks"].first.fetch("totalBytes")
    assert_nil snapshot["unreadable-lists"].fetch("disks")
  end

  test "real agent: the stored values are the ones the agent sent" do
    agent = start
    server = add("real", agent[:url], agent[:token])
    raw = stored = nil
    # The agent measures every 5 seconds. Try again if it did so between our two requests.
    3.times do
      raw = JSON.parse(Net::HTTP.get(URI("#{agent[:url]}/v1/snapshot"), { "Authorization" => "Bearer #{agent[:token]}" }))
      server.read
      stored = server.readings.last.snapshot
      break if raw["collectedAt"] == stored["collectedAt"]
    end

    assert_equal raw, stored
    assert_equal Socket.gethostname, server.reload.info["hostname"]
    assert_equal File.read("/proc/meminfo")[/MemTotal:\s+(\d+)/, 1].to_i * 1024, stored["memory"]["totalBytes"]
  end

  test "real agent: the dashboard shows every value, and so does the report" do
    agent = start
    server = accounts.servers.new(name: "real", url: agent[:url], token: agent[:token])
    assert server.connect_and_save
    sleep 6 # the agent only knows rates after its second measurement
    server.read

    sign_in
    pages = [ dashboard_path, report_path(period: "day") ].map do |path|
      get path
      assert_response :success
      css_select("main").text.squish
    end
    values = expected_values(server.reload)
    assert_operator values.size, :>, 25
    values.each { |value| assert_includes pages.first, value }
    server.info.except("uptimeSeconds").each_value { |value| assert_includes pages.last, value }
  end

  test "real agent: with a certificate made as in the guide" do
    certificate, key = FakeAgent.certificate
    agent = start(certificate:, key:)
    server = accounts.servers.new(name: "tls", url: agent[:url], token: agent[:token])
    assert_not server.connect_and_save
    assert_equal [ I18n.t("agent_problems.certificate_unknown") ], server.errors[:base]

    server.certificate = certificate.to_pem
    assert server.connect_and_save
  end

  test "real agents: one stops, the other is still read, and the first one comes back" do
    first, second = start, start
    servers = [ add("first", first[:url], first[:token]), add("second", second[:url], second[:token]) ]
    stop(first)
    perform_enqueued_jobs { ReadServersJob.perform_later }
    assert_equal [ "unreachable", nil ], servers.map { |server| server.reload.problem }
    assert_equal [ 0, 1 ], servers.map { |server| server.readings.count }

    run_agent(first)
    perform_enqueued_jobs { ReadServersJob.perform_later }
    assert_equal [ nil, nil ], servers.map { |server| server.reload.problem }
    assert_equal [ 1, 2 ], servers.map { |server| server.readings.count }
  end

  test "real agent: one email when it stops, one when it is back, and one for each full disk" do
    agent = start
    server = add("web-1", agent[:url], agent[:token])
    emails = -> { ActionMailer::Base.deliveries.map(&:subject).tap { ActionMailer::Base.deliveries.clear } }
    read = ->(_ = 0) { perform_enqueued_jobs { ReadServersJob.perform_later } }
    read.call
    emails.call

    stop(agent)
    5.times(&read)
    assert_equal [ "web-1 cannot be read" ], emails.call
    run_agent(agent)
    2.times(&read)
    assert_equal [ "web-1 can be read again" ], emails.call

    disks = server.reload.latest_reading.disks
    assert_not_empty disks
    stub_const(Alert, :DISK_FINE, 0) do
      stub_const(Alert, :DISK_FULL, disks.pluck("usedRatio").min) { 2.times(&read) }
    end
    assert_equal disks.map { |disk| "web-1: the disk #{disk["mount"]} is almost full" }.sort, emails.call.sort
  end

  test "real agent: a wrong token" do
    server = accounts.servers.new(name: "x", url: start[:url], token: "wrong")
    assert_not server.connect_and_save
    assert_equal [ I18n.t("agent_problems.token") ], server.errors[:base]
  end

  private

  def accounts = Account.first || create_account

  def add(name, url, token) = accounts.servers.create!(name:, url:, token:, last_read_at: Time.current)

  def start(certificate: nil, key: nil)
    folder = Dir.mktmpdir
    port = Socket.tcp_server_sockets("127.0.0.1", 0) { |sockets| break sockets.first.local_address.ip_port.tap { sockets.each(&:close) } }
    agent = { token: `#{AGENT} --new-token`.strip, url: "#{key ? "https" : "http"}://127.0.0.1:#{port}" }
    File.write("#{folder}/tokens", agent[:token], perm: 0o600)
    agent[:command] = [ AGENT, "--listen", "127.0.0.1:#{port}", "--tokens", "#{folder}/tokens" ]
    if key
      File.write("#{folder}/tls.crt", certificate.to_pem)
      File.write("#{folder}/tls.key", key.private_to_pem, perm: 0o600)
      agent[:command] += [ "--tls-cert", "#{folder}/tls.crt", "--tls-key", "#{folder}/tls.key" ]
    end
    run_agent(agent)
  end

  def run_agent(agent)
    log, writer = IO.pipe
    agent[:pid] = spawn(*agent[:command], out: writer, err: writer)
    writer.close
    lines = []
    Timeout.timeout(10) { lines << log.gets until lines.last&.include?("listening") }
    Thread.new { log.each_line { } } # keep reading: the agent stops when nobody does
    @running << agent
    agent
  end

  def stop(agent)
    @running.delete(agent)
    Process.kill("TERM", agent[:pid])
    Process.wait(agent[:pid])
  end
end
