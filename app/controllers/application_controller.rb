# app/controllers/application_controller.rb

class ApplicationController < ActionController::Base
  # This runs before every action in every controller.
  before_action :set_current_request_details
  before_action :enforce_two_factor_setup
  before_action :set_variant
  before_action :check_banned_ip
  before_action :block_headless_browsers
  before_action :authenticate
  before_action :store_location
  around_action :use_organization_time_zone

  rate_limit to: 50, within: 1.minute, by: -> { request.ip },
             with: -> { handle_rate_limit_exceeded },
             if: -> { !Current.user }

  # An unverified self-serve account can look around but not invite anyone. Every
  # other kind of account is verified by construction.
  def require_verified_email!
    return if Current.user.nil? || Current.user.email_verified?

    redirect_back fallback_location: root_path,
                  alert: "Confirm your email address first — we sent you a link. Press \"Resend\" if it didn't arrive."
  end

  private

  # Render all timestamps in the current user's organization timezone (defaults
  # to Brisbane). Timestamps are stored in UTC; this only affects display.
  def use_organization_time_zone(&block)
    zone = Current.user&.organization&.resolved_time_zone || Organization::DEFAULT_TIME_ZONE
    Time.use_zone(zone, &block)
  end

  def check_banned_ip
    # Admins and social bots are never banned
    return if Current.user&.admin? || social_bot?

    # Instantly bounce IPs that have been caught in the honeypot trap
    if Rails.cache.read("banned_ip_#{request.ip}")
      render plain: "Access Denied. Your IP has been temporarily banned for scraping.", status: :forbidden
    end
  end

  def block_headless_browsers
    # Bypass blocking in tests unless explicitly enabled
    return if Rails.env.test? && request.headers["X-Test-Block-Bots"].blank?
    return if social_bot? || Current.user&.admin?

    user_agent = request.user_agent.to_s.downcase
    if user_agent.match?(/headlesschrome|phantomjs|puppeteer|selenium|playwright|cypress/)
      render plain: "Automated access is not permitted.", status: :forbidden
    end
  end

  def social_bot?
    user_agent = request.user_agent.to_s.downcase
    user_agent.match?(/facebookexternalhit|slackbot|twitterbot|discordbot|whatsapp|googlebot|bingbot|duckduckbot|pinterest|bitlybot|skypeuripreview/)
  end

  # `user` is passed by the sign-in action itself: the person it just authenticated.
  def after_sign_in_path_for(resource_or_default, user: Current.user)
    stored = session.delete(:user_return_to)
    # A return path is only worth following when it is a real, local page — never the
    # root (where everyone lands anyway), an absolute URL, or a protocol-relative one.
    stored = nil if stored.blank? || stored == root_path ||
                    !stored.start_with?("/") || stored.start_with?("//", "/\\")

    stored || home_path_for(user) || resource_or_default
  end

  # Where a signed-in person belongs. Returned as a path rather than a redirect
  # so sign-in can land there directly: an extra hop through "/" would sweep the
  # "Signed in successfully" flash before it is ever rendered.
  #
  # Staff go back to the project they were last working in, when there is one they
  # may open (their own organization's — the platform super admin has none), and to
  # the dashboard otherwise. A member or client with projects shared with them goes
  # back to the last of those they worked in, else to the projects list; one with
  # none goes to their account.
  def home_path_for(user)
    return nil unless user

    if user.staff?
      project = user.last_project
      if project && user.organization_id.present? && project.organization_id == user.organization_id
        project_path(project)
      else
        admin_dashboard_path
      end
    elsif user.organization_id.blank? || !user.project_memberships.exists?
      edit_user_path
    else
      project = user.last_project
      if project && user.project_memberships.exists?(project_id: project.id)
        project_path(project)
      else
        projects_path
      end
    end
  end

  def store_location
    return if Current.user
    return unless request.get? || request.head?

    path = request.path
    # The root is where everyone lands anyway: remembering it would send a person
    # to the home page after signing in instead of to the section they work in.
    return if path == "/"

    ignored_paths = [ "sign_in", "sign_up", "email_verification", "password_reset", "sessions", "users", "favicon" ]

    if ignored_paths.none? { |p| path.include?(p) }
      session[:user_return_to] = request.fullpath
    end
  end

  def authenticate
    return if Current.user
    store_location
    response.set_header("Turbo-Location", sign_in_path) if request.headers["Turbo-Frame"]
    redirect_to sign_in_path, status: :see_other
  end

  def authenticate_user!
    return if Current.user

    store_location
    response.set_header("Turbo-Location", sign_in_path) if request.headers["Turbo-Frame"]
    redirect_to sign_in_path, alert: "You must be signed in to access this page.", status: :see_other
  end

  # A session created before 2FA was required (or before an org turned it on)
  # must enrol before continuing; keep the pending login state and clear the
  # signed-in session so the setup page is reached without another password step.
  def enforce_two_factor_setup
    user = Current.user
    return unless user
    return if controller_path == "email_verifications"
    return if user.two_factor_enabled?
    return unless user.two_factor_required?

    Current.session&.destroy
    cookies.delete(:session_token)
    Current.session = nil
    session[:two_factor_user_id] = user.id
    session[:two_factor_started_at] = Time.current.to_i
    redirect_to two_factor_setup_path
  end

  # Full sign-in after the password (and 2FA when required). Keeps any stored
  # return path for after_sign_in_path_for to consume.
  def sign_in_user!(user)
    purge_expired_sessions
    client_ip = Projexa::ClientIp.from(request)
    session_record = user.sessions.create!(user_agent: request.user_agent, ip_address: client_ip)
    user.sessions.where(user_agent: request.user_agent).where.not(id: session_record.id).delete_all
    Current.session = session_record
    cookies.signed[:session_token] = {
      value: session_record.id,
      httponly: true,
      same_site: :lax,
      expires: Session::INACTIVITY_TIMEOUT.from_now
    }
  end

  # Sweep expired sessions here rather than on every request: an abandoned
  # session never sends another request, so the reactive check in the
  # authenticate callback can never reach it.
  def purge_expired_sessions
    SessionPurge.call
  rescue StandardError => e
    Rails.logger.warn "Session purge on sign-in failed: #{e.class}: #{e.message}"
  end

  # The cookie the sign-in form sets: signed, httponly, expiring with inactivity.
  # Shared by sign-up and invitation acceptance so a new account is signed in.
  def start_session(user)
    record = user.sessions.create!
    # Current.user reads through the session, so this authenticates the request
    # too: sign-up and invitation acceptance land on the right page first time.
    Current.session = record
    # A brand-new account has nowhere to "return to" — without this, accepting an
    # invitation would bounce back to the form it was accepted on.
    session.delete(:user_return_to)
    cookies.signed[:session_token] = {
      value: record.id,
      httponly: true,
      same_site: :lax,
      expires: Session::INACTIVITY_TIMEOUT.from_now
    }
  end

  def set_current_request_details
    Current.user_agent = request.user_agent
    Current.ip_address = request.ip

    session_record = Session.includes(user: { avatar_attachment: :blob }).find_by_id(cookies.signed[:session_token])
    return unless session_record

    # An expired session is treated as no session at all: drop the stale cookie
    # and delete the row so the user is sent back to sign in.
    if session_record.expired?
      session_record.destroy
      cookies.delete(:session_token)
      return
    end

    Current.session = session_record
    Current.user    = session_record.user

    session_record.log_suspicious_change
    session_record.touch_seen!
  end

  def handle_rate_limit_exceeded
    @retry_after_seconds = 60
    response.headers["Retry-After"] = @retry_after_seconds.to_s
    if request.headers["Turbo-Frame"]
      if Current.user
        head :too_many_requests
      else
        render inline: <<~ERB, status: :too_many_requests, layout: false
          <%= turbo_frame_tag request.headers["Turbo-Frame"] do %>
            <div class="flex flex-col items-center justify-center p-12 text-center">
              <div class="text-3xl mb-3">⏳</div>
              <p class="font-bold mb-2">Too many requests</p>
              <p class="text-sm mb-4">Please wait a moment and try again.</p>
            </div>
          <% end %>
        ERB
      end
      return
    end
    render "errors/too_many_requests", status: :too_many_requests, layout: "application"
  end

  def set_variant
    if params[:variant] == "mobile" || params[:mobile] == "true"
      request.variant = :mobile
    elsif browser.device.mobile? && !browser.device.tablet?
      request.variant = :mobile
    end
  end

  def set_noindex
    @noindex = true
    response.headers["X-Robots-Tag"] = "noindex, nofollow"
  end

  # Public HTML pages have no JSON/XML representation; treat other formats as an
  # unacceptable request instead of raising MissingTemplate and emailing an error.
  def require_html_format
    return if request.format.html? || request.format == Mime::ALL

    head :not_acceptable
  end
end
