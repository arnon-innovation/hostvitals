class Accounts::PasswordsController < Devise::PasswordsController
  include LimitsAttempts
end
