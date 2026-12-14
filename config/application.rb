require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Projexa
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.0

    # Background cleanup
    config.active_storage.queues.purge = :low_priority
    config.active_storage.queues.mirror = :low_priority

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    config.assets.paths << Rails.root.join("app/assets/svg")
    config.assets.precompile += %w[*.svg]
    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")
    config.time_zone = ENV.fetch("APP_TIME_ZONE", "UTC")
    config.active_record.time_zone_aware_types = [ :datetime ]

    # Avatars and logos are downscaled in the browser, so the app never asks
    # Active Storage for a derivative. Say so, instead of letting it warn at boot
    # that image_processing (and a native image library) is missing.
    config.active_storage.variant_processor = :disabled
  end
end
