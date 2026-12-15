module ApplicationHelper
  include RailsIcons::Helpers

  # Avatars and logos are stored as uploaded and downscaled in the browser before
  # upload (see avatar_preview_controller.js), so they are served straight from
  # the storage proxy and cropped by CSS — the view fixes the box, `object-cover`
  # does the square crop. That is why this app needs no native image library.
  def user_avatar_tag(user, classes: "", **options)
    if user.avatar.attached?
      # Use the storage proxy path (relative, host-independent) so avatars work
      # with a private bucket in proxy mode.
      image_tag rails_storage_proxy_path(user.avatar),
                class: "rounded-lg object-cover #{classes}", loading: "lazy", **options
    else
      render_initial_avatar(user, classes, **options)
    end
  rescue StandardError => e
    Rails.logger.warn "Avatar render fallback for User #{user.id}: #{e.message}"
    render_initial_avatar(user, classes, **options)
  end

  # The project the top bar's Trade disciplines link points at: the one this request is
  # inside, or the project this person was last working in. nil when there is none
  # they may open (the platform super admin, a first-time admin, a member with
  # nothing shared).
  def nav_structure_project
    user = Current.user
    return nil unless user&.organization_id.present?

    project = @project if defined?(@project)
    project = nil unless project&.persisted? && user.accessible_project?(project)
    project ||= user.last_project if user.last_project && user.accessible_project?(user.last_project)
    project ||= user.sole_accessible_project
    project
  end

  # Cents → "$1,234,567.89" in the project's currency (its own, else the
  # organization's, else AUD).
  def cash(cents, project = nil)
    return "—" if cents.nil?

    currency = project ? project.money_currency : Organization::DEFAULT_CURRENCY
    Money.new(cents.to_i, currency).format
  end

  # The symbol of an ISO currency code, e.g. "$" for AUD — the code itself when
  # Money does not know the currency.
  def currency_symbol(currency)
    Money::Currency.new(currency.to_s.presence || Organization::DEFAULT_CURRENCY).symbol
  rescue Money::Currency::UnknownCurrency
    currency.to_s
  end

  # "5 days" / "2.5 days" — trailing zeros dropped, so a half day reads as a half day.
  def days_text(days)
    value = days.to_d
    number = (value % 1).zero? ? value.to_i.to_s : format("%.2f", value).sub(/0+\z/, "")
    "#{number} #{value == 1 ? 'day' : 'days'}"
  end

  # "+15 days" / "−10 days", as a signed label.
  def signed_days(days)
    value = days.to_d
    return "0" if value.zero?

    "#{value.positive? ? '+' : '−'}#{days_text(value.abs)}"
  end

  # The organization's brand mark for the app header: the uploaded logo when
  # set, else the initial of its name.
  def org_brand_tag(org, classes: "", fallback_text: nil)
    if org&.logo&.attached?
      image_tag rails_storage_proxy_path(org.logo),
                class: "rounded-lg object-cover #{classes}", loading: "lazy", alt: "#{org.name} logo"
    else
      content_tag :div, fallback_text || org&.name&.first&.upcase || "P",
                  class: "rounded-lg bg-accent flex items-center justify-center text-on-dark font-black shadow-md shadow-primary/10 #{classes}"
    end
  rescue StandardError => e
    Rails.logger.warn "Org brand render fallback for Organization #{org&.id}: #{e.message}"
    content_tag :div, fallback_text || "P",
                class: "rounded-lg bg-primary flex items-center justify-center text-on-dark font-black shadow-md shadow-primary/10 #{classes}"
  end

  # Icon for one audit-trail event (see AuditEvent).
  def audit_event_icon(kind)
    case kind.to_s
    when "created" then "plus-circle"
    when "deleted" then "trash"
    when "support_access" then "eye"
    else "pencil"
    end
  end

  # "Chrome on macOS" rather than a 120-character user-agent string. The full string
  # stays available as a tooltip: it is evidence, not a heading.
  def device_label(user_agent)
    ua = user_agent.to_s
    return "Web browser" if ua.blank?
    return "Command line" if ua.start_with?("curl", "Wget", "HTTPie")

    browser =
      if ua.include?("Edg/") then "Edge"
      elsif ua.include?("OPR/") then "Opera"
      elsif ua.include?("Chrome/") then "Chrome"
      elsif ua.include?("Firefox/") then "Firefox"
      elsif ua.include?("Safari/") then "Safari"
      else ua.split("/").first.presence || "Device"
      end

    platform =
      if ua.include?("iPhone") then "iPhone"
      elsif ua.include?("iPad") then "iPad"
      elsif ua.include?("Android") then "Android"
      elsif ua.include?("Mac OS X") then "macOS"
      elsif ua.include?("Windows") then "Windows"
      elsif ua.include?("Linux") then "Linux"
      end

    platform ? "#{browser} on #{platform}" : browser
  end

  private

  def render_initial_avatar(user, classes, **options)
    content_tag :div, class: "rounded-lg bg-primary flex items-center justify-center font-bold text-on-dark shadow-lg shadow-primary/10 #{classes}", **options do
      user.username&.first&.upcase || "?"
    end
  end
end
