require "simplecov"
SimpleCov.start "rails" do
  add_group "Helpers", "app/helpers"
  add_filter "test/"
end

ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "support/env_helpers"

# Mail settings are read straight from ENV, and CI has no .env — so without this
# an invitation would be refused there for "email isn't set up" while passing on
# a developer's machine. Tests treat email as configured; the ones that care
# switch it off with with_env (see support/env_helpers.rb).
ENV["SMTP_USER"] = "test@smtp.example" if ENV["SMTP_USER"].blank?
ENV["SMTP_PASSWORD"] = "test-password" if ENV["SMTP_PASSWORD"].blank?

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    # FIX: Change this to 1 to prevent Postgres Segmentation Faults on macOS
    parallelize(workers: 1)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    include EnvHelpers

    # The default cash flow's project view, where the project details live.
    def cash_flow_view_path(project, cash_flow = nil, **options)
      project_cash_flow_path(project, cash_flow || ensure_cash_flow(project), **options)
    end

    # A project created in tests starts with no cash flow; create a balanced first one
    # when a test needs a cash flow view without exercising the creation wizard.
    def ensure_cash_flow(project)
      project.default_cash_flow ||
        project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced")
    end

    # Sign in through the real form so the session cookie is the one the app sets.
    def sign_in_as(user, password: "Secret1*3*5*")
      # Reset the integration session (clears cookies) so switching users
      # mid-test works. The app redirects an already-authenticated user away
      # from the sign-in form, so a stale session cookie would otherwise block
      # the new login. reset! is a no-op guard for non-integration contexts.
      reset! if respond_to?(:reset!)
      post sign_in_url, params: { email: user.email.presence || user.username, password: password }
      user
    end
  end
end
