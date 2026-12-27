ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

class ActiveSupport::TestCase
  PASSWORD = "correct horse battery"

  setup { Rails.cache.clear }

  def create_account(email: "ann@example.com", **options)
    Account.create!(email:, password: PASSWORD, **options)
  end
end

class ActionDispatch::IntegrationTest
  def sign_in(email: "ann@example.com", password: PASSWORD, **options)
    post account_session_path, params: { account: { email:, password:, **options } }
  end
end
