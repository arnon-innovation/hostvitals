Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = true
  config.consider_all_requests_local = false

  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # A proxy in front of the app handles HTTPS.
  config.assume_ssl = true
  config.force_ssl = true

  # Only answer to our own name. Building the assets needs no name.
  host = ENV["SECRET_KEY_BASE_DUMMY"] ? "localhost" : ENV.fetch("APP_HOST")
  config.hosts = [ host ]
  config.host_authorization = { exclude: ->(request) { request.path == "/up" } }

  config.log_tags = [ :request_id ]
  config.logger = ActiveSupport::TaggedLogging.logger(STDOUT)
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")
  config.silence_healthcheck_path = "/up"
  config.active_support.report_deprecations = false

  # Counts sign-in attempts. Enough for one server process.
  config.cache_store = :memory_store

  config.action_mailer.default_url_options = { host: host, protocol: "https" }
  if ENV["SMTP_URL"].present?
    smtp = URI.parse(ENV["SMTP_URL"])
    config.action_mailer.delivery_method = :smtp
    config.action_mailer.smtp_settings = {
      address: smtp.host,
      port: smtp.port || 587,
      user_name: smtp.user && URI.decode_uri_component(smtp.user),
      password: smtp.password && URI.decode_uri_component(smtp.password),
      authentication: smtp.user && :plain,
      enable_starttls: true
    }.compact
  else
    config.action_mailer.perform_deliveries = false
  end

  config.i18n.fallbacks = true
  config.active_record.dump_schema_after_migration = false
  config.active_record.attributes_for_inspect = [ :id ]
end
