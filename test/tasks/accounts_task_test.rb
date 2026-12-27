require "test_helper"
require "rake"

class AccountsTaskTest < ActionDispatch::IntegrationTest
  setup { Rails.application.load_tasks unless Rake::Task.task_defined?("accounts:admin") }
  teardown { Rake::Task["accounts:admin"].reenable }

  test "prints a link that leads to a working administrator account" do
    output, = capture_io { Rake::Task["accounts:admin"].invoke("ann@example.com") }

    get output[%r{http://\S+}]
    assert_response :success
    assert_select "input[name='account[password]']"
    assert Account.find_by!(email: "ann@example.com").admin?
  end

  test "explains a wrong email address" do
    _, errors = capture_io do
      assert_raises(SystemExit) { Rake::Task["accounts:admin"].invoke("ann") }
    end
    assert_match "Email is invalid", errors
  end
end
