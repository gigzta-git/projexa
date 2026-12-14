require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Store uploaded files on the local file system (see config/storage.yml for options).
  # config.active_storage.service = :local
  config.active_storage.service = :google
  config.active_storage.redirect_to_service = false # Use Proxy mode for better SEO/Social sharing

  # Assets are served from the same origin as the app (single Render service),
  # so we do NOT set an absolute asset_host — relative "/assets/..." paths
  # resolve to whatever host the browser is on. Only set asset_host if you
  # front assets with a separate CDN (ASSET_HOST).
  config.asset_host = ENV["ASSET_HOST"] if ENV["ASSET_HOST"].present?

  # Host used for absolute URLs in mailers and Active Storage proxy links.
  # Derived from APP_HOST when set; otherwise fall back to the Render external
  # hostname or a sensible default. This is only needed for links that must be
  # absolute (emails, shared image URLs) — not for serving the app itself.
  app_host = ENV["APP_HOST"].presence ||
             ENV["RENDER_EXTERNAL_HOSTNAME"].presence ||
             "localhost"

  config.action_controller.default_url_options = { host: app_host, protocol: "https" }
  config.action_mailer.default_url_options = config.action_controller.default_url_options
  config.action_mailer.asset_host = "https://#{app_host}"
  Rails.application.routes.default_url_options = config.action_controller.default_url_options

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = true

  # Skip http-to-https redirect for the default health check endpoint.
  # config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Change to "debug" to log everything (including potentially personally-identifiable information!)
  config.log_level = ENV["RAILS_LOG_LEVEL"] || "info"

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  config.cache_store = :solid_cache_store

  # Use the lightweight in-process adapter for background discovery
  config.active_job.queue_adapter = :async
  # config.solid_queue.connects_to = { database: { writing: :queue } }

  # Ignore bad email addresses and do not raise email delivery errors.
  # Set this to true and configure the email server for immediate delivery to raise delivery errors.
  # config.action_mailer.raise_delivery_errors = false

  config.action_mailer.perform_deliveries = true
  config.action_mailer.delivery_method = :smtp
  config.action_mailer.smtp_settings = {
    address: "smtp-relay.brevo.com",
    domain: ENV.fetch("MAIL_DOMAIN", "example.com"),
    port: 587,
    user_name: ENV["SMTP_USER"],
    password: ENV["SMTP_PASSWORD"],
    authentication: :login,
    enable_starttls_auto: true
  }

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Enable DNS rebinding protection and other `Host` header attacks.
  # `.onrender.com` covers any Render service hostname; APP_HOST (and any names in
  # ALLOWED_HOSTS) cover custom domains, in both the apex and www spelling — a
  # redirect between them would otherwise 403 on the host it lands on.
  require Rails.root.join("config/allowed_hosts")
  config.hosts = ProjexaConfig::AllowedHosts.call

  # Skip DNS rebinding protection for the default health check endpoint.
  config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
end
