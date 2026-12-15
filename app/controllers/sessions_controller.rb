class SessionsController < ApplicationController
  skip_before_action :authenticate, only: %i[ new create dev_create ]
  skip_before_action :store_location, only: %i[ new create dev_create ]
  # An already-signed-in user has no business on the sign-in form -> send
  # them into the app instead of rendering the login screen under the authed layout.
  before_action :redirect_if_authenticated, only: %i[ new create dev_create ]
  before_action :set_noindex, only: %i[ new ]
  before_action :set_session, only: :destroy

  # A person signs in once; twenty goes at it in fifteen minutes from one address is
  # a script. The per-username lockout below is what actually stops guessing — this
  # only stops the machine fanning out.
  rate_limit to: 20, within: 15.minutes,
             by: -> { request.ip },
             with: -> { handle_rate_limit_exceeded },
             only: [ :create ],
             name: "login-attempts-ip"

  def new
    response.headers["Cache-Control"] = "no-store"
  end

  def create
    # Honeypot check - bots will fill this field
    if params[:website].present?
      Rails.logger.warn "Login honeypot triggered: IP=#{request.ip}, Email=#{params[:email]}, User-Agent=#{request.user_agent}"
      sleep(2)
      redirect_to root_path, notice: "Signed in successfully"
      return
    end

    login = params[:email].to_s.downcase.strip

    # Locked for this username: say when to try again, and say the same thing
    # whether or not the account exists.
    if (wait = Projexa::LoginThrottle.retry_after(username: login))
      Rails.logger.warn "Login locked: IP=#{request.ip} username=#{login.inspect} wait=#{wait}s"
      return redirect_to sign_in_path(email_hint: login),
                        alert: "Too many attempts for that account — try again in #{wait_in_words(wait)}."
    end

    user = User.find_by(email: login) || User.find_by("lower(username) = ?", login)

    if user && user.authenticate(params[:password])
      Projexa::LoginThrottle.clear!(username: login)
      sign_in_user!(user)

      redirect_to after_sign_in_path_for(root_path, user: user), notice: "Signed in successfully"
    else
      count = Projexa::LoginThrottle.record_failure!(username: login)
      Rails.logger.warn "Login failed: IP=#{request.ip} username=#{login.inspect} attempts=#{count}"
      redirect_to sign_in_path(email_hint: params[:email]), alert: "Email or password is incorrect"
    end
  end

  # Development convenience: sign in as any existing account from the sign-in
  # page, with no password. Refused outright outside development so the route
  # can never become an authentication bypass.
  def dev_create
    return head :not_found unless Rails.env.development?

    user = User.find_by(id: params[:user_id])
    unless user
      return redirect_to sign_in_path, alert: "Pick a user to sign in as."
    end

    sign_in_user!(user)
    redirect_to after_sign_in_path_for(root_path, user: user),
                notice: "Signed in as #{user.username} (development sign-in)"
  end

  def destroy
    @session.destroy
    redirect_to sign_in_path, notice: "Signed out successfully"
  end

  private

  # One row per device, not one per sign-in: signing in replaces the older row
  # for that device.
  def sign_in_user!(user)
    # Sweep expired sessions here rather than on every request: an abandoned
    # session never sends another request, so the reactive check in
    # ApplicationController can never reach it.
    purge_expired_sessions

    client_ip = Projexa::ClientIp.from(request)
    @session = user.sessions.create!(user_agent: request.user_agent, ip_address: client_ip)
    user.sessions.where(user_agent: request.user_agent)
        .where.not(id: @session.id).delete_all
    # Authenticated from here on. Current.user reads through the session.
    Current.session = @session
    cookies.signed[:session_token] = {
      value: @session.id,
      httponly: true,
      same_site: :lax,
      expires: Session::INACTIVITY_TIMEOUT.from_now
    }
  end

  def redirect_if_authenticated
    redirect_to root_path if Current.user
  end

  def set_session
    @session = Current.user.sessions.find(params[:id])
  end

  # Best-effort: a failed sweep must never block a sign-in. Called only after
  # the password has been verified, so a failed or brute-force attempt costs no
  # database work.
  def purge_expired_sessions
    SessionPurge.call
  rescue StandardError => e
    Rails.logger.warn "Session purge on sign-in failed: #{e.class}: #{e.message}"
  end

  # "2 minutes", "45 seconds" — a wait nobody has to convert.
  def wait_in_words(seconds)
    return "under a minute" if seconds < 60

    minutes = (seconds / 60.0).ceil
    ActionController::Base.helpers.pluralize(minutes, "minute")
  end
end
