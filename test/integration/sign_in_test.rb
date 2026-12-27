require "test_helper"

class SignInTest < ActionDispatch::IntegrationTest
  test "every page needs an account" do
    get root_path
    assert_redirected_to new_account_session_path
    follow_redirect!
    assert_select "[role=alert]", "Sign in to continue."
  end

  test "signs in and out" do
    create_account(name: "Ann")

    sign_in
    assert_redirected_to root_path
    follow_redirect!
    assert_select "h1", "Servers"
    assert_select ".who", /Ann/

    delete destroy_account_session_path
    get root_path
    assert_redirected_to new_account_session_path
  end

  test "an account from the first version of this app can sign in" do
    account = create_account
    # Made by bcrypt as that version did: format 2a, cost 10, no pepper.
    account.update_columns(encrypted_password: BCrypt::Engine.hash_secret("old password", BCrypt::Engine.generate_salt(10)))
    assert_match(/\A\$2a\$10\$/, account.encrypted_password)

    sign_in(password: "old password")
    assert_redirected_to root_path
  end

  test "a wrong password and an unknown account get the same answer" do
    create_account

    sign_in(password: "wrong password")
    assert_response :unprocessable_content
    wrong = css_select(".message").text

    sign_in(email: "bob@example.com")
    assert_response :unprocessable_content
    assert_equal wrong, css_select(".message").text
    assert_predicate wrong, :present?
  end

  test "the password is never sent back" do
    create_account
    sign_in(password: "wrong password")
    assert_no_match "wrong password", response.body
  end

  test "guessing is slowed down, even when the last guess is right" do
    create_account
    LimitsAttempts::ATTEMPTS.times { sign_in(password: "wrong password") }

    sign_in
    assert_redirected_to new_account_session_path
    assert_equal "180", response.headers["Retry-After"]
    get root_path
    assert_redirected_to new_account_session_path

    travel LimitsAttempts::PERIOD + 1.second
    sign_in
    assert_redirected_to root_path
  end

  test "remember me survives closing the browser" do
    create_account
    sign_in(remember_me: "1")
    cookie = cookies["remember_account_token"]
    assert_predicate cookie, :present?

    reset!
    cookies["remember_account_token"] = cookie
    get root_path
    assert_response :success
  end

  test "forms are protected against other sites" do
    create_account
    ActionController::Base.allow_forgery_protection = true
    sign_in
    assert_response :unprocessable_content
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  test "nobody can sign up" do
    assert_no_difference("Account.count") do
      post "/session", params: { account: { email: "eve@example.com", password: PASSWORD, password_confirmation: PASSWORD } }
    end
    assert_response :not_found
    get "/session/sign_up"
    assert_response :not_found
  end

  test "pages load nothing from other sites" do
    get new_account_session_path
    assert_response :success
    assert_match "default-src 'self'", response.headers["Content-Security-Policy"]
    assert_empty css_select("[src], link[href]").map { |tag| tag["src"] || tag["href"] }.grep(%r{\A(https?:)?//})
  end
end
