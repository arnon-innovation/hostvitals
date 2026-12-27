require "test_helper"

class PagesTest < ActionDispatch::IntegrationTest
  setup do
    @ann = create_account
    sign_in
  end

  test "the dashboard shows every value of the agent" do
    server = add_server
    get dashboard_path
    assert_response :success
    assert_select "h2", "web-1"

    page = css_select("[data-refresh]").text.squish
    values = expected_values(server)
    assert_operator values.size, :>, 30
    values.each { |value| assert_includes page, value }
    assert_select "time-chart", 3 + %w[disks network io].sum { |group| FakeAgent.example("/v1/snapshot")[group].size }
  end

  test "values the agent does not know are shown as no data" do
    unknown = ->(name) { AgentClient::GROUPS[name].transform_values { nil } }
    add_server cpu: unknown["cpu"], memory: unknown["memory"], load: unknown["load"], disks: nil, network: [], io: nil
    [ root_path, dashboard_path, report_path ].each do |path|
      get path
      assert_response :success
      assert_match "No data", response.body
      assert_no_match(/\b0\.0%|\b0 B\b|\b0\.00\b/, response.body)
    end
  end

  test "the index shows the values of every server, and none for one that is not read now" do
    add_server
    add_server name: "down", state: { problem: "timeout" }
    add_server name: "late", state: { last_read_at: 4.minutes.ago.floor }
    get root_path
    assert_select "tbody tr", 3
    assert_select "tr", /web-1.*Working.*%/m
    assert_select "tr", /down.*No answer within 5 seconds.*Not known now/m
    assert_select "tr", /late.*stopped reading this server.*Not known now/m
  end

  test "the dashboard says when the values are old" do
    add_server state: { problem: "unreachable" }
    get dashboard_path
    assert_select ".message.problem", /last known values, from .* ago/
  end

  test "the report adds up the period" do
    server = add_server
    server.update_columns(created_at: 10.minutes.ago)
    add_reading server, 5.minutes.ago, cpu: { usedRatio: 0.9 }
    get report_path, params: { period: "day" }
    assert_response :success
    assert_select ".report", /Report for web-1.*2 of 10 minutes \(20\.0%\)/m
    assert_select "tr", /CPU used.*90\.0%/m
    assert_select "[data-print]"
  end

  test "nobody opens a server of another account" do
    bobs = add_server(name: "bobs", account: create_account(email: "bob@example.com"))
    mine = add_server
    [ dashboard_path, report_path ].each do |path|
      get path, params: { server: bobs.id }
      assert_response :not_found
      get path, params: { server: mine.id }
      assert_response :success
      assert_no_match "bobs", response.body
    end
    [ root_path, setting_path ].each do |path|
      get path
      assert_no_match "bobs", response.body
    end
  end

  test "an administrator does not see the servers of others either" do
    bobs = add_server(name: "bobs", account: create_account(email: "bob@example.com"))
    @ann.update!(admin: true)
    get dashboard_path, params: { server: bobs.id }
    assert_response :not_found
    [ root_path, dashboard_path, report_path, setting_path ].each do |path|
      get path
      assert_no_match "bobs", response.body
    end
  end

  test "every page works without servers, without readings, and with a strange address" do
    pages = [ root_path, dashboard_path, report_path, setting_path ]
    pages.each { |path| get path; assert_response :success, path }
    create_server(fake_agent, account: @ann)
    pages.each { |path| get path; assert_response :success, path }
    [ { period: "x" }, { period: [ "day" ] }, { period: { a: 1 } }, { server: "" } ].each do |params|
      get dashboard_path, params: params
      assert_response :success
    end
    get dashboard_path, params: { server: [ "1" ] }
    assert_response :not_found
  end

  test "every page needs an account" do
    delete destroy_account_session_path
    [ root_path, dashboard_path, report_path, setting_path ].each do |path|
      get path
      assert_redirected_to new_account_session_path
    end
    patch setting_path, params: { account: { name: "x" } }
    assert_redirected_to new_account_session_path
    post accounts_path, params: { account: { email: "x@example.com" } }
    assert_redirected_to new_account_session_path
  end

  test "a server that was not read for so long that its values were removed" do
    server = add_server state: { last_read_at: 31.days.ago, problem: "timeout", failed_reads: 9 }
    server.readings.update_all(read_at: 31.days.ago)
    RemoveOldValuesJob.perform_now
    { root_path => "Not known now", dashboard_path => "There are no values of the last 30 days.", report_path => "No values were read in this period." }.each do |path, message|
      get path
      assert_response :success
      assert_select "main", /#{message}/
    end
  end

  test "names of an agent are shown as text" do
    add_server disks: [ { mount: "<script>alert(1)</script>", usedRatio: 0.5 } ]
    [ root_path, dashboard_path, report_path ].each do |path|
      get path
      assert_match "&lt;script&gt;alert(1)", response.body
      assert_no_match "<script>alert(1)", response.body
    end
  end

  test "times are in the time zone of the browser" do
    server = add_server
    server.readings.sole.update!(snapshot: server.readings.sole.snapshot.merge("collectedAt" => "2026-12-27T20:00:00Z"))
    { "Asia/Bangkok" => "28 Dec 2026 03:00", "Nowhere" => "27 Dec 2026 20:00", nil => "27 Dec 2026 20:00" }.each do |zone, time|
      cookies[:time_zone] = zone
      get dashboard_path
      assert_select "time", time
    end
  end

  private

  def add_server(name: "web-1", account: @ann, state: {}, **values)
    now = Time.current.floor
    create_server(fake_agent, account:, name:, last_read_at: now, info: FakeAgent.example("/v1/info")).tap do |server|
      add_reading server, now, **values
      server.update_columns(state) if state.any?
    end
  end
end
