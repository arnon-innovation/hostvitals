class SettingsController < ApplicationController
  # Otherwise somebody at an unlocked computer could try many passwords.
  rate_limit to: 10, within: 3.minutes, only: :update, by: -> { current_account.id },
    with: -> { redirect_to setting_path, status: :see_other, alert: "Too many tries. Wait 3 minutes, then try again." }

  before_action :find_lists

  def show
  end

  def update
    # The page also shows the account outside the form, so the form gets a copy to change.
    @account = Account.find(current_account.id)
    if @account.update_with_password(params.expect(account: %i[name email password password_confirmation current_password]))
      bypass_sign_in(@account)
      redirect_to setting_path, status: :see_other, notice: "The changes were saved."
    else
      render :show, status: :unprocessable_content
    end
  end

  private

  def find_lists
    @account = current_account
    @servers = current_account.servers.order(:name, :id)
    @accounts = Account.order(:email) if current_account.admin?
  end
end
