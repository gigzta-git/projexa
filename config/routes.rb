Rails.application.routes.draw do
  # What address does the app see for me? Plain text, no login, noindex.
  get "ip", to: "client_ips#show", as: :client_ip

  # Silence Chrome DevTools noise
  get "/.well-known/appspecific/com.chrome.devtools.json", to: ->(env) { [ 204, {}, [ "" ] ] }

  # Authentication
  get  "sign_in", to: "sessions#new"
  post "sign_in", to: "sessions#create"
  # Development-only shortcut: pick any account instead of typing its password.
  # The action refuses to run outside development.
  post "sign_in/dev", to: "sessions#dev_create", as: :dev_sign_in

  # Every stored file goes through the app's own guard instead of Active Storage's proxy, which
  # checks the signed id but never the caller. App routes are matched before the engine's appended
  # ones, so these shadow it. The `redirect` pair matters as much as the `proxy` pair: with a
  # private bucket it would 302 to a working storage URL. Representations are disabled here, so
  # they answer 404 rather than being guessed at.
  get "rails/active_storage/blobs/proxy/:signed_id/*filename", to: "files#show",
      as: :guarded_blob_proxy, format: false
  get "rails/active_storage/blobs/redirect/:signed_id/*filename", to: "files#show",
      as: :guarded_blob_redirect, format: false
  get "rails/active_storage/representations/proxy/:signed_blob_id/:variation_key/*filename",
      to: "files#unavailable", as: :guarded_representation_proxy, format: false
  get "rails/active_storage/representations/redirect/:signed_blob_id/:variation_key/*filename",
      to: "files#unavailable", as: :guarded_representation_redirect, format: false

  # Proving a self-serve sign-up's address.
  # The token is a query parameter, not a path segment: it is a signed blob and a path
  # segment would have to survive format and encoding parsing on the way back in.
  get "verify_email", to: "email_verifications#show", as: :verify_email
  post "verify_email", to: "email_verifications#create", as: :resend_email_verification

  # Self-serve account creation: an organization and its first admin.
  get  "sign_up", to: "sign_ups#new", as: :sign_up
  post "sign_up", to: "sign_ups#create"

  # Early-access interest from the public landing page.
  resources :interests, only: [ :create ]

  # Public SEO sitemap.
  get "sitemap.xml", to: "sitemaps#show", defaults: { format: :xml }, as: :sitemap

  # Public legal and contact pages linked from the landing footer.
  get "terms", to: "public_pages#terms", as: :terms
  get "privacy", to: "public_pages#privacy", as: :privacy
  get "refunds", to: "public_pages#refunds", as: :refunds
  get "contact", to: "public_pages#contact", as: :contact

  # Public PWA files: installable manifest, root-scoped service worker and offline fallback.
  get "manifest.webmanifest", to: "pwa#manifest", defaults: { format: :json }, as: :pwa_manifest
  get "service-worker.js", to: "pwa#service_worker", defaults: { format: :js }, as: :pwa_service_worker
  get "offline", to: "pwa#offline", as: :pwa_offline

  # Public ALTCHA challenge for the interest form.
  get "altcha/challenge", to: "altcha#challenge", defaults: { format: :json }, as: :altcha_challenge

  # Public HTML sample reports linked from the landing page.
  get "demo/cash-flow-report", to: "demo_reports#cash_flow", as: :demo_cash_flow_report
  get "demo/monthly-cash-flow-forecast", to: "demo_reports#monthly_forecast", as: :demo_monthly_cash_flow_forecast
  get "demo/schedule-gantt", to: "demo_reports#schedule_gantt", as: :demo_schedule_gantt

  resources :sessions, only: [ :destroy ]

  # Two-factor authentication: challenge after password sign-in and first-time setup.
  get  "two_factor", to: "two_factor#show", as: :two_factor
  post "two_factor", to: "two_factor#verify"
  get  "two_factor/setup", to: "two_factor#setup", as: :two_factor_setup
  post "two_factor/setup", to: "two_factor#enable"
  get  "two_factor/recovery_codes", to: "two_factor#recovery_codes", as: :two_factor_recovery_codes
  # Signed-in users opting in to two-factor authentication from their account.
  get  "account/two_factor/setup", to: "two_factor#account_setup", as: :account_two_factor_setup
  post "account/two_factor/setup", to: "two_factor#account_enable"

  # Accepting an invitation sets the first password.
  resources :invitations, only: %i[ edit update ], param: :token

  # Members never change a password in a form here: they ask for an emailed link
  # (and give an email address first when the account has none).
  resource  :password, only: [ :edit, :update ] do
    post :link
  end

  namespace :identity do
    resource :email,          only: [ :edit, :update ]
    resource :password_reset, only: [ :new, :edit, :create, :update ]
  end

  # Account / profile
  resource :user, only: [ :edit, :update ] do
    get :profile, on: :member
  end

  # The project area: the trade structure, the cash flow forecast, imports, delays and
  # payment certificates. It sits outside /admin because the members a project is
  # shared with work here too.
  resources :projects, controller: "admin/projects" do
    member do
      # Removing a project asks for its name to be typed first.
      get :confirm_destroy
      get :overview
      get :cash_flow, defaults: { format: :pdf }
      # The trade × month cash flow grid (Forecast, with a Baseline switch).
      get :summary
      # Reporting report pages and their graph output downloads.
      get "reporting/reports/:report_key", to: "admin/reporting#report", as: :reporting_report
      get "reporting/charts/:chart_key/:output", to: "admin/reporting#output", as: :reporting_output
      # One upload for both files: the cash flow workbook and the programme.
      post :import
    end
    # The import report: the latest import in full detail, and every earlier one.
    # From here the client can also fix what the import could not: edit a trade's
    # match pattern (and re-match it) or link a programme activity to a trade.
    resources :imports, only: %i[ index show ], controller: "admin/project_imports" do
      collection do
        post :match_trade
        post :link_activity
      end
    end
    # Payment schedules / certificates received: certified actuals that adjust the
    # forecast, kept with their Schedule of Values lines for visibility and audit.
    resources :payment_certificates, only: %i[ index show create destroy ],
              controller: "admin/payment_certificates" do
      member do
        # A certificate is uploaded as a draft: confirming it applies it to the forecast.
        post :confirm
      end
    end
    # Contractor progress claims (XLSX): uncertified claims reduce the forecast from
    # their claim month forward until a payment certificate covers them.
    resources :progress_claims, only: %i[ show new edit create update destroy ],
              controller: "admin/progress_claims" do
      collection do
        # Members generate a progress claim from the cash flow's trade breakdown.
        post :generate
      end
      member do
        post :confirm
        post :issue
        get :document
      end
    end
    resources :trade_disciplines, only: %i[ index show ], controller: "admin/trade_disciplines"
    # Recorded delay events (weather days actually lost, and later other kinds).
    resources :delays, only: %i[ create destroy ], controller: "admin/project_delays"
    # Approved additions and variations: cost added to the forecast, spread over a window.
    # A project's named cash flows: views of the same plan with their own stance.
    # Each cash flow holds the project details (trades, delays, variations, imports,
    # reports) in that stance.
    resources :cash_flows, only: %i[ new create show edit update destroy ], controller: "admin/cash_flows" do
      member do
        patch :make_default
        # Make a private, editable copy of this cash flow for the current user.
        post :duplicate
        get :summary
        get :document, action: :cash_flow
        # Deleting asks for the cash flow's name to be typed first.
        get :confirm_destroy
        # Sharing a cash flow with other people who have access to its project.
        get :share, to: "admin/cash_flow_shares#show"
        patch :share, to: "admin/cash_flow_shares#update"
        # The first cash flow's guided setup: import the workbook, then the schedule.
        get "setup/:step", action: :setup, as: :setup
      end
    end
    resources :variations, only: %i[ show create edit update destroy ], controller: "admin/project_variations" do
      # The variation's own costed, dated activities.
      resources :activities, only: %i[ create edit update destroy ], controller: "admin/variation_activities"
    end
    resources :trades, only: %i[ show new create edit update destroy ], controller: "admin/trades" do
      member do
        # Inline edit of one month's cash from the Summary grid.
        patch :adjust_month
      end
      # The trade's own costed, dated activities.
      resources :activities, only: %i[ create edit update destroy ], controller: "admin/trade_activities" do
        collection do
          # Dedicated upload screen when the trade already has activities to lock.
          get "import/new", to: "admin/trade_activities#import_form", as: :new_import
          # Replaces this trade's unlocked activities from a one-trade XLSX spreadsheet.
          post :import
        end
      end
      # Programme activities linked to a trade by hand.
      resources :activity_links, only: %i[ create destroy ], controller: "admin/activity_links"
      # A delay recorded against just this trade ("same as for the whole project").
      resources :delays, only: %i[ create destroy ], controller: "admin/project_delays"
    end
  end

  # Admin Portal
  namespace :admin do
    # The organization's audit trail, searchable by person, kind and date.
    resources :activity, only: [ :index ]

    # Landing: the dashboard, for organization admins and the super_admin alike.
    root to: "dashboard#root"
    get "dashboard", to: "dashboard#index", as: :dashboard

    # People: an organization's own users, managed by its admin. The platform
    # super_admin sees every organization's users and assigns each to one.
    resources :users do
      member do
        patch :toggle_role
        # Choose a password for someone without an email address (they cannot use
        # the emailed password link).
        patch :set_password
        # A pending invite can be sent again: the token carries invited_at, so
        # refreshing it restarts the seven days and retires the old link.
        post :resend_invitation
        # Which projects a member may open (ticks on the member's own page).
        patch :project_access, to: "user_project_access#update"
      end
    end

    # The platform super admin creates tenants here (organization + its first admin
    # as an invited account) as well as seeing them; sign-up creates them too.
    resources :organizations, only: %i[ index show new create ]

    # Inviting a teammate: they set their own password from the email.
    resources :invitations, only: %i[ new create ]

    # An admin's settings for their own organization (name, timezone, logo).
    resource :organization_settings, only: %i[ edit update ], as: :organization_settings
  end

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  get "up" => "rails/health#show", as: :rails_health_check

  # Stealth trap door for web scrapers (instantly bans IPs via ApplicationController check_banned_ip)
  get "/_sys/metrics/trap", to: "honeypot#trap", as: :honeypot_trap

  # Signed-in landing page
  root to: "home#index"
end
