namespace :accounts do
  desc "Create an administrator, or a new password link for one: bin/rails 'accounts:admin[you@example.com]'"
  task :admin, [ :email ] => :environment do |_task, args|
    token = Account.make_admin(args.email)
    link = Rails.application.routes.url_helpers.edit_account_password_url(
      reset_password_token: token, **Rails.application.config.action_mailer.default_url_options)
    puts "Open this link within 6 hours to choose a password:", link
  rescue ActiveRecord::RecordInvalid => error
    abort error.message
  end
end
