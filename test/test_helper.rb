ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "support/fake_agent"

class ActiveSupport::TestCase
  PASSWORD = "correct horse battery"

  setup { Rails.cache.clear }

  teardown { @agents&.each(&:close) }

  def fake_agent(...)
    FakeAgent.new(...).tap { |agent| (@agents ||= []) << agent }
  end

  def create_server(agent, account: Account.first || create_account, name: "web-1", **options)
    account.servers.create!(name:, url: agent.url, token: FakeAgent::TOKEN, last_read_at: Time.current, **options)
  end

  def add_reading(server, read_at, **values)
    server.readings.create!(read_at:, snapshot: FakeAgent.example("/v1/snapshot").merge(values.deep_stringify_keys))
  end

  # Every value of the last reading, written as on the dashboard.
  def expected_values(server)
    write = ActionController::Base.helpers.extend(ValuesHelper)
    all = server.info.merge(server.latest_reading.snapshot)
    leaves = ->(name, value) do
      case value
      when Hash then value.flat_map { |key, inner| leaves[key, inner] }
      when Array then value.flat_map { |inner| leaves[name, inner] }
      else
        [ case name
          when /Ratio$/ then write.percent(value)
          when /PerSecond$/ then write.rate(value)
          when /Bytes/ then name == "swapUsedBytes" && all["memory"]["swapTotalBytes"] == 0 ? "No swap" : write.bytes(value)
          when /^avg/ then write.decimal(value)
          when "uptimeSeconds" then write.uptime(value)
          when "collectedAt" then Time.iso8601(value).utc.strftime("%-d %b %Y %H:%M")
          else value.to_s
          end ]
      end
    end
    leaves[nil, all]
  end

  def create_account(email: "ann@example.com", **options)
    Account.create!(email:, password: PASSWORD, **options)
  end
end

class ActionDispatch::IntegrationTest
  def sign_in(email: "ann@example.com", password: PASSWORD, **options)
    post account_session_path, params: { account: { email:, password:, **options } }
  end
end
