require "test_helper"

class AccountTest < ActiveSupport::TestCase
  test "make_admin creates an administrator who cannot sign in before choosing a password" do
    token = Account.make_admin(" Ann@Example.com ")

    account = Account.find_by!(email: "ann@example.com")
    assert account.admin?
    assert_equal account, Account.with_reset_password_token(token)
    assert_not account.valid_password?("")
  end

  test "make_admin keeps the password and the owner of an existing account" do
    account = create_account(name: "Ann")

    assert_no_difference("Account.count") { Account.make_admin("ann@example.com") }

    account.reload
    assert account.admin?
    assert_equal "Ann", account.name
    assert account.valid_password?(PASSWORD)
  end

  test "make_admin refuses something that is not an email address" do
    assert_raises(ActiveRecord::RecordInvalid) { Account.make_admin("ann") }
    assert_raises(ActiveRecord::RecordInvalid) { Account.make_admin(nil) }
  end

  test "a new account is not an administrator" do
    assert_not create_account.admin?
  end

  test "short passwords are refused" do
    assert_not Account.new(email: "ann@example.com", password: "a" * 11).valid?
    assert Account.new(email: "ann@example.com", password: "a" * 12).valid?
  end
end
