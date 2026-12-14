class Session < ApplicationRecord
  # How long a session may sit idle before it must be re-authenticated. Every
  # request slides the window forward, so active users are never interrupted.
  INACTIVITY_TIMEOUT = 30.days

  belongs_to :user

  before_create do
    self.last_seen_at ||= Time.current
    self.expires_at ||= INACTIVITY_TIMEOUT.from_now

    if Rails.env.test?
      self.user_agent = Current.user_agent || "Test User Agent"
      self.ip_address = Current.ip_address || "127.0.0.1"
    else
      self.user_agent = Current.user_agent
      self.ip_address = Current.ip_address
    end
  end

  scope :active, -> { where(expires_at: nil).or(where(expires_at: Time.current..)) }
  scope :expired, -> { where(expires_at: ...Time.current) }

  def expired?
    expires_at.present? && expires_at <= Time.current
  end

  # Slide the inactivity window forward and note the last-seen time. Called on
  # each authenticated request; saves only when it actually moves to avoid a
  # write per request.
  def touch_seen!
    now = Time.current
    return if last_seen_at.present? && last_seen_at > now - 1.minute

    update_columns(last_seen_at: now, expires_at: INACTIVITY_TIMEOUT.from_now, updated_at: now)
  end

  # IP/UA drift is suspicious but not proof of compromise, so it is logged
  # rather than enforced (mobile networks and browsers rotate addresses).
  def log_suspicious_change
    return if Rails.env.test?
    return if ip_address.blank? || ip_address == Current.ip_address

    Rails.logger.warn "Session IP changed: #{ip_address} -> #{Current.ip_address}"
  end
end
