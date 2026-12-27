Devise.setup do |config|
  require "devise/orm/active_record"

  # Tokens are signed with SECRET_KEY_BASE. There is no second secret to keep.
  config.mailer_sender = ENV.fetch("MAIL_FROM", "hostvitals@localhost")
  config.case_insensitive_keys = [ :email ]
  config.strip_whitespace_keys = [ :email ]
  config.paranoid = true # never say whether an account exists
  config.skip_session_storage = [ :http_auth ]
  config.stretches = Rails.env.test? ? 1 : 12
  config.expire_all_remember_me_on_sign_out = true
  config.password_length = 12..72 # bcrypt ignores anything after 72 bytes
  config.reset_password_within = 6.hours
  config.scoped_views = true
  config.sign_out_via = :delete
  config.responder.error_status = :unprocessable_content
  config.responder.redirect_status = :see_other
end
