# There is no sign-up: an administrator adds the accounts, and gives each person a link for choosing a password.
class AccountsController < ApplicationController
  before_action :only_administrators

  def create
    account, token = Account.invite(params.expect(account: [ :email ])[:email])
    if token
      flash[:invitation] = { "email" => account.email, "link" => edit_account_password_url(reset_password_token: token) }
      redirect_to setting_path, status: :see_other
    else
      redirect_to setting_path, status: :see_other, alert: account.errors.full_messages.to_sentence
    end
  end

  private

  def only_administrators
    raise ActiveRecord::RecordNotFound unless current_account.admin?
  end
end
