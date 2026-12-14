Rails.application.routes.draw do
  # What address does the app see for me? Plain text, no login, noindex.
  get "ip", to: "client_ips#show", as: :client_ip

  # Silence Chrome DevTools noise
  get "/.well-known/appspecific/com.chrome.devtools.json", to: ->(env) { [ 204, {}, [ "" ] ] }

  # Authentication
  get  "sign_in", to: "sessions#new"
  post "sign_in", to: "sessions#create"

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

  resources :sessions, only: [ :destroy ]

  # Accepting an invitation sets the first password.
  resources :invitations, only: %i[ edit update ], param: :token

  resource  :password, only: [ :edit, :update ]

  namespace :identity do
    resource :email,          only: [ :edit, :update ]
    resource :password_reset, only: [ :new, :edit, :create, :update ]
  end

  # Account / profile
  resource :user, only: [ :edit, :update ] do
    get :profile, on: :member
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
        # A pending invite can be sent again: the token carries invited_at, so
        # refreshing it restarts the seven days and retires the old link.
        post :resend_invitation
      end
    end

    # The platform super admin creates tenants here (organization + its first admin
    # as an invited account) as well as seeing them; sign-up creates them too.
    resources :organizations, only: %i[ index show new create ]

    # Inviting a teammate: they set their own password from the email.
    resources :invitations, only: %i[ new create ]

    # A project's trade structure — disciplines, the trades beneath them — and the
    # recorded delay events that stretch its cash forecast.
    resources :projects do
      member do
        get :cash_flow, defaults: { format: :pdf }
        # One upload for both files: the cash flow workbook and the programme.
        post :import
      end
      resources :trade_disciplines, only: %i[ index show ]
      # Recorded delay events (weather days actually lost, and later other kinds).
      resources :delays, only: %i[ create destroy ], controller: "project_delays"
      resources :trades, only: %i[ show new create edit update destroy ] do
        resources :activities, only: %i[ create destroy ], controller: "trade_activities"
      end
    end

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
