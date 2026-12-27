class Accounts::SessionsController < Devise::SessionsController
  include LimitsAttempts
end
