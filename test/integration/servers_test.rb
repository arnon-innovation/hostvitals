require "test_helper"

class ServersTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup { create_account }

  test "adds a server, and shows and changes it without giving the token away" do
    certificate = FakeAgent.certificate
    agent = fake_agent(tls: certificate)
    log = capture_log do
      sign_in
      get new_server_path
      assert_response :success

      submit name: "web-1", url: agent.url, token: FakeAgent::TOKEN, certificate: certificate.first.to_pem
      assert_redirected_to root_path
      follow_redirect!
      assert_select "tbody tr", 1
      assert_select "tbody", /web-1.*Working/m
      pages = [ response.body ]

      server = Server.sole
      get edit_server_path(server)
      pages << response.body
      patch server_path(server), params: { server: { name: "", url: agent.url, token: "a-newly-typed-token", certificate: "" } }
      assert_response :unprocessable_content
      pages << response.body
      perform_enqueued_jobs { ReadServersJob.perform_later }

      pages.each { |page| assert_no_match(/#{FakeAgent::TOKEN}|a-newly-typed-token/, page) }
    end
    assert_match "ReadServerJob", log
    assert_match "INSERT INTO \"servers\"", log
    assert_no_match(/#{FakeAgent::TOKEN}|a-newly-typed-token/, log)
  end

  test "says why a server cannot be added, and keeps what was typed except the token" do
    sign_in
    agent = fake_agent
    submit name: "web-1", url: agent.url, token: "wrong-token"
    assert_response :unprocessable_content
    assert_select "[role=alert]", /did not accept the token/
    assert_select "input[name='server[name]'][value='web-1']"
    assert_no_match "wrong-token", response.body
    assert_equal 0, Server.count
  end

  test "nobody sees or changes the servers of another account" do
    server = create_server(fake_agent, account: create_account(email: "bob@example.com", admin: true), name: "bobs")
    sign_in

    get root_path
    assert_no_match "bobs", response.body
    get edit_server_path(server)
    assert_response :not_found
    patch server_path(server), params: { server: { name: "mine", url: server.url, token: "", certificate: "" } }
    assert_response :not_found
    delete server_path(server)
    assert_response :not_found
    assert_equal "bobs", server.reload.name
  end

  test "a server cannot be given to another account" do
    sign_in
    bob = create_account(email: "bob@example.com")
    agent = fake_agent
    submit name: "web-1", url: agent.url, token: FakeAgent::TOKEN, account_id: bob.id
    assert_empty bob.servers
    assert_equal 1, Server.count
  end

  test "removes a server" do
    create_server(fake_agent)
    sign_in
    delete server_path(Server.sole)
    assert_redirected_to setting_path
    assert_equal 0, Server.count
  end

  test "shows a problem and when the last reading was" do
    create_server(fake_agent, problem: "timeout", last_read_at: 3.hours.ago)
    sign_in
    get root_path
    assert_select "td.problem", /No answer within 5 seconds/
    assert_select "tbody", /about 3 hours ago/
  end

  test "names are shown as text" do
    create_server(fake_agent, name: "<script>alert(1)</script>")
    sign_in
    get root_path
    assert_select "tbody th a", "<script>alert(1)</script>"
    assert_select "tbody script", 0
  end

  test "every server page needs an account" do
    server = create_server(fake_agent)
    get edit_server_path(server)
    assert_redirected_to new_account_session_path
    submit name: "x"
    assert_redirected_to new_account_session_path
    delete server_path(server)
    assert_equal 1, Server.count
  end

  test "trying many addresses is slowed down" do
    sign_in
    21.times { submit name: "web-1", url: "http://203.0.113.10", token: "x" }
    assert_redirected_to root_path
    assert_equal "Too many tries. Wait 3 minutes, then try again.", flash[:alert]
  end

  private

  def submit(certificate: "", **settings) = post(servers_path, params: { server: { certificate:, **settings } })

  def capture_log
    output = StringIO.new
    logger = ActiveSupport::TaggedLogging.new(Logger.new(output, level: Logger::DEBUG))
    Rails.logger.broadcast_to(logger)
    old, Rails.logger.level = Rails.logger.level, Logger::DEBUG
    yield
    output.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
    Rails.logger.level = old
  end
end
