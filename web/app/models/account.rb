class Account < ApplicationRecord
  # There is no sign-up. Whoever can add a server decides where this app connects,
  # so an administrator creates the accounts.
  devise :database_authenticatable, :recoverable, :rememberable, :trackable, :validatable

  has_many :servers

  validates :name, length: { maximum: 100 }

  # Adds an account. Returns it with a token for choosing a password, or with an error and no token.
  # The link may get lost, so this works again until the person has signed in. After that it would take over the account.
  def self.invite(email)
    account = find_or_initialize_by(email: email.to_s.strip.downcase)
    account.password = Devise.friendly_token(40) if account.new_record?
    if account.sign_in_count.positive?
      account.errors.add(:email, :taken)
      [ account, nil ]
    else
      [ account, (account.set_reset_password_token if account.save) ]
    end
  end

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
