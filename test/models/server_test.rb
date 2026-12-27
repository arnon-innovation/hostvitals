require "test_helper"

class ServerTest < ActiveSupport::TestCase
  test "connect_and_save keeps the first answer" do
    server = new_server(fake_agent)
    assert server.connect_and_save

    assert_equal "web-1", server.reload.info["hostname"]
    assert_equal FakeAgent.example("/v1/snapshot"), server.readings.sole.snapshot
    assert_in_delta Time.current, server.last_read_at, 5
    assert_nil server.problem
  end

  test "connect_and_save saves nothing when the agent does not answer" do
    server = new_server(fake_agent, token: "wrong")
    assert_no_difference([ "Server.count", "Reading.count" ]) { assert_not server.connect_and_save }
    assert_equal [ I18n.t("agent_problems.token") ], server.errors[:base]
  end

  test "a new name needs no connection" do
    agent = fake_agent
    server = create_server(agent)
    agent.close
    server.assign_settings(name: "db-1", url: agent.url, token: "", certificate: "")
    assert server.connect_and_save
    assert_equal [ "db-1", FakeAgent::TOKEN ], [ server.reload.name, server.token ]
  end

  test "the saved token never goes to a new address" do
    server = create_server(fake_agent)
    other = fake_agent
    server.assign_settings(name: "web-1", url: other.url, token: "", certificate: "")

    assert_not server.connect_and_save
    assert server.errors.include?(:token)
    assert_empty other.requests

    server.assign_settings(name: "web-1", url: other.url, token: FakeAgent::TOKEN, certificate: "")
    assert server.connect_and_save
  end

  test "read adds to the history, and starts again after a failure" do
    agent = fake_agent
    server = create_server(agent)
    server.read
    good = agent.answers["/v1/snapshot"]
    agent.answers["/v1/snapshot"] = [ 500, {} ]
    last = server.reload.last_read_at
    2.times { server.read }

    assert_equal [ "agent_failed", 2, last, 1 ], [ server.reload.problem, server.failed_reads, server.last_read_at, server.readings.count ]

    agent.answers["/v1/snapshot"] = good
    server.read
    assert_equal [ nil, 0, 2 ], [ server.reload.problem, server.failed_reads, server.readings.count ]
    assert_operator server.last_read_at, :>, last
  end

  test "an answer from the old address is dropped when the address changed meanwhile" do
    server = nil
    slow = ->(socket) do
      Server.where(id: server.id).update_all(url: "https://new.example.com")
      socket.close
    end
    server = create_server(fake_agent("/v1/info" => slow))
    server.read
    assert_equal [ nil, 0 ], [ server.reload.problem, server.failed_reads ]
  end

  test "the token is encrypted in the database" do
    server = create_server(fake_agent)
    row = Server.connection.select_one("select * from servers").to_s
    assert_no_match FakeAgent::TOKEN, row
    assert_no_match FakeAgent::TOKEN, server.inspect
    assert_equal FakeAgent::TOKEN, server.reload.token
  end

  test "after SECRET_KEY_BASE changed, the token can be typed again" do
    agent = fake_agent
    server = create_server(agent)
    Server.where(id: server.id).update_all("token = replace(token, '\"p\":\"', '\"p\":\"AAAA')")

    server = Server.find(server.id)
    server.read
    assert_equal "token_unreadable", server.reload.problem

    server = Server.find(server.id).without_unreadable_token
    server.assign_settings(name: "renamed", url: agent.url, token: "", certificate: "")
    assert_not server.connect_and_save
    assert_equal [ :token ], server.errors.attribute_names

    server.assign_settings(name: "web-1", url: agent.url, token: FakeAgent::TOKEN, certificate: "")
    assert server.connect_and_save
    assert_equal [ nil, FakeAgent::TOKEN ], [ server.reload.problem, server.token ]
  end

  test "refuses settings that cannot work" do
    agent = fake_agent
    create_server(agent)
    { name: " ", url: "http://203.0.113.10", token: "two words", certificate: "text" }.each do |field, value|
      server = new_server(fake_agent, field => value)
      assert_not server.valid?
      assert_equal [ field ], server.errors.attribute_names
    end
    assert new_server(agent).tap(&:valid?).errors.include?(:url), "the same address twice"

    key = "-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----"
    assert_match "private key", new_server(fake_agent, certificate: key).tap(&:valid?).errors[:certificate].sole
  end

  test "spaces around a pasted token do not matter" do
    assert new_server(fake_agent, token: " #{FakeAgent::TOKEN}\n").connect_and_save
  end

  test "removing a server removes its history" do
    server = new_server(fake_agent)
    server.connect_and_save
    assert_difference("Reading.count", -1) { server.destroy! }
  end

  private

  def new_server(agent, **options)
    (Account.first || create_account).servers.new(name: "web-1", url: agent.url, token: FakeAgent::TOKEN, **options)
  end
end
