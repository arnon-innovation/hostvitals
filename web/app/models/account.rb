class Account < ApplicationRecord
  # There is no sign-up. Whoever can add a server decides where this app connects,
  # so an administrator creates the accounts.
  devise :database_authenticatable, :recoverable, :rememberable, :trackable, :validatable

  has_many :servers

  # Creates an administrator, or makes the account one. Returns a token for choosing a password.
  def self.make_admin(email)
    account = find_or_initialize_by(email: email.to_s.strip.downcase)
    account.password = Devise.friendly_token(40) if account.new_record?
    account.update!(admin: true)
    account.set_reset_password_token
  end

  # Devise keeps this protected, because it only sends the token by email.
  public :set_reset_password_token
end
