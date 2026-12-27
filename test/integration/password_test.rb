require "test_helper"

class PasswordTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  NEW_PASSWORD = "another good password"

  test "a forgotten password can be changed with the link in the email" do
    create_account
    assert_emails(1) { post account_password_path, params: { account: { email: "ann@example.com" } } }

    link = ActionMailer::Base.deliveries.last.body.to_s[%r{http://\S+}]
    get link
    assert_response :success

    choose_password link[/token=(.+)\z/, 1]
    assert_redirected_to root_path
    assert Account.first.valid_password?(NEW_PASSWORD)
  end

  test "an unknown email address gets the same answer and no email" do
    create_account
    post account_password_path, params: { account: { email: "ann@example.com" } }
    known = [ response.status, response.location, flash[:notice] ]

    assert_emails(0) { post account_password_path, params: { account: { email: "bob@example.com" } } }
    assert_equal known, [ response.status, response.location, flash[:notice] ]
  end

  test "a link works once" do
    token = Account.make_admin("ann@example.com")
    choose_password token
    delete destroy_account_session_path

    choose_password token, "a third good password"
    assert_response :unprocessable_content
    assert Account.first.valid_password?(NEW_PASSWORD)
  end

  test "a link stops working after 6 hours" do
    token = Account.make_admin("ann@example.com")
    travel 6.hours + 1.minute
    choose_password token
    assert_response :unprocessable_content
    assert_not Account.first.valid_password?(NEW_PASSWORD)
  end

  test "asking for links is slowed down" do
    (LimitsAttempts::ATTEMPTS + 1).times { post account_password_path, params: { account: { email: "ann@example.com" } } }
    assert_equal "180", response.headers["Retry-After"]
  end

  private

  def choose_password(token, password = NEW_PASSWORD)
    put account_password_path, params: { account: { reset_password_token: token, password:, password_confirmation: password } }
  end
end
