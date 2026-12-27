# Tries again for about 4 hours when the mail server does not take an email.
class SendEmailJob < ActionMailer::MailDeliveryJob
  retry_on StandardError, wait: :polynomially_longer, attempts: 10
  discard_on ActiveJob::DeserializationError # the server was removed meanwhile
end
