require "test_helper"

class SettingTest < ActionDispatch::IntegrationTest
  NEW = "another long password"

  setup do
    @ann = create_account
    sign_in
  end

  test "changes the name and the password, and stays signed in" do
    change name: "Ann", password: NEW, password_confirmation: NEW
    assert_redirected_to setting_path
    follow_redirect!
    assert_response :success
    assert_select ".who", /Ann/
    assert @ann.reload.valid_password?(NEW)
  end

  test "changing nothing but the name keeps the password" do
    change name: "Ann", password: "", password_confirmation: ""
    assert_equal [ "Ann", true ], [ @ann.reload.name, @ann.valid_password?(PASSWORD) ]
  end

  test "says where alerts go, or that none can be sent" do
    get setting_path
    assert_select "section", /An email goes to ann@example.com when a server cannot be read 3 times in a row, and when a disk is 80% full/

    ActionMailer::Base.perform_deliveries = false
    get setting_path
    assert_select ".problem", /No alerts are sent/
  ensure
    ActionMailer::Base.perform_deliveries = true
  end

  test "needs the current password for every change" do
    [ "", "wrong password here" ].each do |current_password|
      change name: "Eve", email: "eve@example.com", password: NEW, password_confirmation: NEW, current_password: current_password
      assert_response :unprocessable_content
      assert_select "[role=alert]", /Current password/
      assert_select ".who", /ann@example.com/
      assert_no_match(/wrong password here|#{NEW}/, response.body)
    end
    assert_equal [ "", "ann@example.com", true ], [ @ann.reload.name, @ann.email, @ann.valid_password?(PASSWORD) ]
  end

  test "guessing the current password is slowed down" do
    10.times { change name: "Eve", current_password: "wrong password here" }
    change name: "Eve"
    assert_redirected_to setting_path
    assert_equal "", @ann.reload.name
  end

  test "nobody becomes an administrator here" do
    change name: "Ann", admin: true
    assert_not @ann.reload.admin?
    post accounts_path, params: { account: { email: "new@example.com" } }
    assert_response :not_found
    assert_equal 1, Account.count
    get setting_path
    assert_select "#accounts", 0
  end

  test "an administrator adds an account, and the person chooses a password" do
    @ann.update!(admin: true)
    bob = -> { Account.find_by(email: "bob@example.com") }
    old = invite("Bob@Example.com ")
    link = invite("bob@example.com")
    assert_not_equal old, link
    assert_not bob.call.admin?

    get setting_path
    assert_select "#new_email:not([value])"
    assert_no_match link[/token=(.*)/, 1], response.body

    delete destroy_account_session_path
    get link
    token = css_select("#account_reset_password_token").first["value"]
    put account_password_path, params: { account: { reset_password_token: token, password: NEW, password_confirmation: NEW } }
    follow_redirect!
    assert_select ".who", /bob@example.com/
    assert_select "#accounts", 0

    # A new link now would let the administrator take over the account.
    delete destroy_account_session_path
    sign_in
    digest = bob.call.encrypted_password
    post accounts_path, params: { account: { email: "bob@example.com" } }
    assert_equal "Email has already been taken", flash[:alert]
    assert_nil flash[:invitation]
    assert_equal [ digest, nil ], [ bob.call.encrypted_password, bob.call.reset_password_token ]
  end

  test "an account needs a real address" do
    @ann.update!(admin: true)
    post accounts_path, params: { account: { email: "nobody" } }
    assert_equal "Email is invalid", flash[:alert]
    assert_equal 1, Account.count
  end

  private

  def change(current_password: PASSWORD, **account)
    patch setting_path, params: { account: { email: "ann@example.com", current_password:, **account } }
  end

  def invite(email)
    post accounts_path, params: { account: { email: } }
    follow_redirect!
    css_select(".link").text
  end
end
