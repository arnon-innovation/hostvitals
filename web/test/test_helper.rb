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

  def create_account(email: "ann@example.com", **options)
    Account.create!(email:, password: PASSWORD, **options)
  end
end

class ActionDispatch::IntegrationTest
  def sign_in(email: "ann@example.com", password: PASSWORD, **options)
    post account_session_path, params: { account: { email:, password:, **options } }
  end
end
