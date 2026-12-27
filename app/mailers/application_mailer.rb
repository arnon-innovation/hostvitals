class ApplicationMailer < ActionMailer::Base
  self.delivery_job = SendEmailJob
  default from: -> { Devise.mailer_sender }
  layout "mailer"
end
