require "test_helper"

class AgentClientTest < ActiveSupport::TestCase
  SCHEMAS = FakeAgent::API.dig("components", "schemas")

  test "reads everything the API describes, unchanged" do
    reading = read(fake_agent)
    assert_equal FakeAgent.example("/v1/info"), reading.info
    assert_equal FakeAgent.example("/v1/snapshot"), reading.snapshot
  end

  test "keeps exactly the fields in openapi.yaml" do
    groups = { "cpu" => "Cpu", "memory" => "Memory", "load" => "Load", "disks" => "Disk", "network" => "NetworkInterface", "io" => "IoDevice" }
    known = AgentClient::GROUPS.merge(AgentClient::LISTS)

    assert_equal SCHEMAS.dig("Group", "enum").sort, known.keys.sort
    assert_equal SCHEMAS.dig("Info", "properties").keys, AgentClient::INFO.keys
    groups.each { |name, schema| assert_equal SCHEMAS.dig(schema, "properties").keys, known[name].keys, name }
  end

  test "keeps null as null, and leaves out fields it does not know" do
    snapshot = FakeAgent.example("/v1/snapshot").deep_dup
    snapshot["cpu"]["usedRatio"] = nil
    snapshot["disks"] = nil
    snapshot["io"] = []
    snapshot["load"]["future"] = snapshot["future"] = "new"

    kept = read(fake_agent("/v1/snapshot" => snapshot)).snapshot
    assert_nil kept["cpu"].fetch("usedRatio")
    assert_nil kept.fetch("disks")
    assert_equal [], kept["io"]
    assert_not kept.key?("future")
    assert_not kept["load"].key?("future")
  end

  test "sends the token in a header and nowhere else" do
    agent = fake_agent
    read(agent)
    2.times do
      path, headers = agent.requests.pop
      assert_equal "Bearer #{FakeAgent::TOKEN}", headers["authorization"]
      assert_no_match FakeAgent::TOKEN, path
    end
  end

  test "works below a path, as behind a proxy" do
    agent = fake_agent("/a/v1/info" => FakeAgent.example("/v1/info"), "/a/v1/snapshot" => FakeAgent.example("/v1/snapshot"))
    assert_equal "web-1", AgentClient.new(url: "#{agent.url}/a", token: FakeAgent::TOKEN).read.info["hostname"]
  end

  test "ignores the proxy settings of the machine" do
    ENV["http_proxy"] = "http://127.0.0.1:1"
    assert read(fake_agent)
  ensure
    ENV.delete("http_proxy")
  end

  test "names the problem" do
    assert_problem :token, fake_agent, token: "wrong"
    assert_problem :busy, fake_agent("/v1/snapshot" => [ 429, {}, { "Retry-After" => 1 } ])
    assert_problem :agent_failed, fake_agent("/v1/info" => [ 500, {} ])
    assert_problem :agent_failed, fake_agent("/v1/info" => [ 502, "<html>" ])
    assert_problem :not_agent, fake_agent("/v1/snapshot" => [ 404, {} ])
    assert_problem :unreachable, fake_agent("/v1/snapshot" => ->(socket) { socket.close })
    assert_problem :unreachable, fake_agent.tap(&:close)
    error = assert_raises(AgentClient::Error) { AgentClient.new(url: "https://no-such-name.invalid", token: "x").read }
    assert_equal "unknown_name", error.problem
  end

  test "every problem has a text" do
    source = Rails.root.join("lib/agent_client.rb").read + Rails.root.join("app/models/server.rb").read
    used = source.scan(/Error, :(\w+)|then :(\w+)|else :(\w+)/).flatten.compact.uniq
    used << "not_read" # not a problem of the agent: Server#state
    assert_equal I18n.t("agent_problems").keys.map(&:to_s).sort, used.sort
  end

  test "does not follow redirects, so the token stays with the agent" do
    other = fake_agent
    assert_problem :not_agent, fake_agent("/v1/snapshot" => [ 302, "", { "Location" => "#{other.url}/v1/snapshot" } ])
    assert_empty other.requests
  end

  test "refuses answers that are not from an agent" do
    good = FakeAgent.example("/v1/snapshot")
    [ "<html>", "[]", "null", "{}", "{\"collectedAt\":\"yesterday\"}", "\xff".b, "[" * 10_000,
      good.merge("cpu" => "fast"), good.merge("cpu" => nil), good.merge("cpu" => { "usedRatio" => "0.5" }),
      good.merge("cpu" => { "usedRatio" => -1 }), good.merge("disks" => {}), good.merge("disks" => [ 1 ]),
      good.merge("disks" => [ { "mount" => "/\0" } ]), good.to_json.sub("0.18", "1e999")
    ].each { |body| assert_problem :not_agent, fake_agent("/v1/snapshot" => body) }
  end

  test "stops reading an answer that is too long" do
    sent = 0
    endless = lambda do |socket|
      socket.write("HTTP/1.1 200 OK\r\n\r\n")
      loop { sent += socket.write("x" * 65_536) }
    end
    assert_problem :not_agent, fake_agent("/v1/snapshot" => endless)
    assert_operator sent, :<, 20.megabytes
  end

  test "does not unpack a compressed answer" do
    bomb = ActiveSupport::Gzip.compress("0" * 5.megabytes)
    agent = fake_agent("/v1/snapshot" => [ 200, bomb, { "Content-Encoding" => "gzip" } ])
    assert_problem :not_agent, agent
    assert_equal "identity", agent.requests.pop.last["accept-encoding"]
  end

  test "gives up after 5 seconds in all, even when the answer keeps dripping" do
    drip = lambda do |socket|
      socket.write("HTTP/1.1 200 OK\r\n")
      loop { socket.write("X-Drip: 1\r\n"); sleep 0.5 }
    end
    [ fake_agent("/v1/snapshot" => drip), fake_agent("/v1/info" => ->(_) { sleep }) ].map do |agent|
      Thread.new do
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        assert_problem :timeout, agent
        assert_in_delta 5, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, 1.5
      end
    end.each(&:join)
  end

  test "trusts a certificate only when it was given, fits the address and is valid today" do
    good = FakeAgent.certificate
    agent = fake_agent(tls: good)
    assert read(agent, certificate: good.first.to_pem)
    assert_problem :certificate_unknown, agent
    assert_problem :certificate_unknown, agent, certificate: FakeAgent.certificate.first.to_pem

    other_name = FakeAgent.certificate(name: "IP:127.0.0.2")
    assert_problem :certificate_name, fake_agent(tls: other_name), certificate: other_name.first.to_pem
    old = FakeAgent.certificate(from: Time.now - 7200, to: Time.now - 3600)
    assert_problem :certificate_dates, fake_agent(tls: old), certificate: old.first.to_pem
  end

  test "sends nothing before the certificate is checked" do
    agent = fake_agent(tls: FakeAgent.certificate)
    assert_problem :certificate_unknown, agent
    assert_empty agent.requests
  end

  test "says when there is no HTTPS" do
    agent = fake_agent
    error = assert_raises(AgentClient::Error) { AgentClient.new(url: agent.url.sub("http:", "https:"), token: "x").read }
    assert_equal "no_https", error.problem
  end

  test "accepts only addresses that keep the token safe" do
    { "https://web-1.example.com:9443" => "https://web-1.example.com:9443",
      " HTTPS://Web-1.Example.com:9443/ " => "https://web-1.example.com:9443",
      "https://203.0.113.10/agent/" => "https://203.0.113.10/agent",
      "https://[2001:db8::1]:9443" => "https://[2001:db8::1]:9443",
      "http://localhost:9443" => "http://localhost:9443",
      "http://127.0.0.1:9443" => "http://127.0.0.1:9443",
      "http://[::1]:9443" => "http://[::1]:9443" }.each { |typed, url| assert_equal url, AgentClient.clean_url(typed), typed }

    [ nil, "", "web-1:9443", "203.0.113.10", "ftp://web-1", "file:///etc/passwd", "https://", "https:///x", "http://web-1.example.com",
      "http://203.0.113.10:9443", "http://127.0.0.1.example.com", "http://localhost.example.com", "http://0.0.0.0", "https://me:secret@web-1", "https://web-1?x=1", "https://web-1#x",
      "https://web-1:0", "https://web-1:99999", "https://web 1", "https://web-1\r\nX: 1", "javascript:alert(1)" ].each do |typed|
      assert_nil AgentClient.clean_url(typed), typed
    end
    assert_raises(ArgumentError) { AgentClient.new(url: "http://203.0.113.10", token: "x") }
  end

  test "neither the client nor an error shows the token" do
    client = AgentClient.new(url: "http://127.0.0.1:1", token: FakeAgent::TOKEN)
    assert_no_match FakeAgent::TOKEN, client.inspect
    assert_no_match FakeAgent::TOKEN, assert_raises(AgentClient::Error) { client.read }.full_message
  end

  private

  def read(agent, token: FakeAgent::TOKEN, **options) = AgentClient.new(url: agent.url, token:, **options).read

  def assert_problem(name, agent, **options)
    assert_equal name.to_s, assert_raises(AgentClient::Error, name.to_s) { read(agent, **options) }.problem
  end
end
