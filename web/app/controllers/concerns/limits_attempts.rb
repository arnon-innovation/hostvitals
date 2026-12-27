# Slows down password guessing. Rails has rate_limit for this, but Devise checks
# the password in a callback that runs before it, so a correct guess would get through.
module LimitsAttempts
  extend ActiveSupport::Concern

  ATTEMPTS = 10
  PERIOD = 3.minutes

  included do
    prepend_before_action :limit_attempts, only: :create
  end

  private

  def limit_attempts
    count = Rails.cache.increment("attempts:#{controller_path}:#{request.remote_ip}", 1, expires_in: PERIOD)
    return if count.nil? || count <= ATTEMPTS

    response.headers["Retry-After"] = PERIOD.to_i.to_s
    redirect_to new_account_session_path, status: :see_other, alert: "Too many tries. Wait 3 minutes, then try again."
  end
end
