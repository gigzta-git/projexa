source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use pg as the database for Active Record
gem "pg", "~> 1.7"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Use Tailwind CSS [https://github.com/rails/tailwindcss-rails]
gem "tailwindcss-rails"
# Build JSON APIs with ease [https://github.com/rails/jbuilder]
gem "jbuilder"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
gem "bcrypt", "~> 3.1.21"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ mswin mingw x64_mingw jruby ]

# Use the database-backed adapters for Rails.cache, Active Job, and Action Cable
gem "solid_cache"
gem "solid_queue"
gem "solid_cable"

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# No image_processing / ruby-vips: avatars and logos are downscaled in the browser
# before upload and served as stored, so there are no server-side derivatives and
# no native image library to install.

gem "google-cloud-storage", "~> 1.63"

gem "pagy", "~> 43.2"

# Ruby 3.4 no longer ships csv as a default gem, and roo requires it.
gem "csv", "~> 3.3"

# Read the client's Excel workbooks directly, so the trade structure import needs no
# manual "save as CSV" step. (Brings nokogiri with it.)
gem "roo", "~> 2.10"

# Programme import: MSPDI XML (Project's own export) with Nokogiri, and text out of a
# printed PDF for the printout contractors actually send.
gem "pdf-reader", "~> 2.17"

# The project cash flow report: laid out in Ruby, no browser on the server.
gem "prawn", "~> 2.5"
gem "prawn-table", "~> 0.2"

# prawn loads "matrix" at boot but does not declare it, and the production bundle
# excludes the test group it would otherwise arrive with.
gem "matrix", "~> 0.4"

# Currency arithmetic and formatting for the project cash model: every amount is
# stored in cents, and money keeps the display honest.
gem "money", "~> 6.19"

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri mswin mingw x64_mingw ], require: "debug/prelude"

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", "~> 8.1", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false
  gem "dotenv-rails"
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"
  gem "foreman"
end

group :test do
  # Use system testing [https://guides.rubyonrails.org/testing.html#system-testing]
  gem "capybara"
  gem "minitest", "~> 5.0"
  gem "minitest-mock"
end

gem "selenium-webdriver"

gem "browser", "~> 6.2"

gem "rails_icons", "~> 1.10"

gem "simplecov", "~> 0.22.0", group: :test

# A request that never finishes holds a Puma thread for ever; with a small pool a
# handful of those is a denial of service. Rack::Timeout kills them and logs it.
gem "rack-timeout"

# Production error emails: an exception that reaches the user also reaches the
# person who can fix it, through the SMTP the app already uses.
gem "exception_notification"

gem "chartkick", "~> 5.3"

# Proof-of-work CAPTCHA for the public interest form.
gem "altcha", "~> 3.1"

# TOTP two-factor authentication and setup QR codes.
gem "rotp", "~> 6.3"
gem "rqrcode", "~> 2.2"
