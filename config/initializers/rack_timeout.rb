# frozen_string_literal: true

# Rack::Timeout: a request that runs too long is terminated and its thread freed, so
# a stuck client or an expensive page cannot pin the whole pool. The timeout is
# generous enough for report PDFs and CSV exports; anything slower is a bug or an
# attack, and either way it must not hold a worker indefinitely.
#
# The gem reads RACK_TIMEOUT_SERVICE_TIMEOUT itself; this only supplies a default and
# keeps the suite free of wall-clock dependence.
ENV["RACK_TIMEOUT_SERVICE_TIMEOUT"] ||= "25"

if Rails.env.test?
  Rack::Timeout.unregister_state_change_observer(:service_timeout)
end
