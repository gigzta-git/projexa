class Organization < ApplicationRecord
  include ImageValidatable
  validates_image :logo

  # The login tenant. Sign-up creates one and its first admin; that admin then
  # manages the organization's people. A platform super_admin belongs to none.
  has_many :users, dependent: :destroy
  # Projects: a trade structure, its cash flow, the programme and the recorded delays.
  has_many :projects, dependent: :destroy

  # Org logo, shown in the app header in place of the admin's own avatar.
  # Served as uploaded (downscaled in the browser before upload, like
  # User#avatar), so the shared upload partial and avatar helper can be reused.
  has_one_attached :logo

  attr_accessor :remove_logo
  # See User#handle_avatar_removal: destructive, so only after a successful save.
  after_save :handle_logo_removal

  # Rails "friendly" timezone name (what time_zone_select submits and
  # Time.use_zone accepts), e.g. "Brisbane" -> Australia/Brisbane.
  DEFAULT_TIME_ZONE = "Brisbane"

  # The currencies an admin can choose for the organization. AUD is the default;
  # every amount in the app formats in the chosen currency.
  DEFAULT_CURRENCY = "AUD"
  CURRENCIES = %w[AUD NZD USD GBP EUR CAD SGD JPY AED INR].freeze

  # Sign-up creates the organization, so two accounts can't share a name.
  validates :name, presence: true, uniqueness: { case_sensitive: false }
  validates :currency, inclusion: { in: CURRENCIES }
  validate :time_zone_is_known

  # Select options reading "Australian Dollar — AUD ($)".
  def self.currency_options
    CURRENCIES.map do |code|
      currency = Money::Currency.new(code)
      [ "#{currency.name} — #{code} (#{currency.symbol})", code ]
    end
  end

  # A stored code Money no longer knows (or a blank one) falls back to AUD.
  def resolved_currency
    CURRENCIES.include?(currency) ? currency : DEFAULT_CURRENCY
  end

  def time_zone_is_known
    return if time_zone.blank?
    return if ActiveSupport::TimeZone[time_zone]

    errors.add(:time_zone, "is not a known timezone")
  end

  # Display timestamps in this organization's zone. A stored zone Rails no longer
  # knows (or a blank one) falls back to the default rather than raising.
  def resolved_time_zone
    tz = time_zone.presence || DEFAULT_TIME_ZONE
    ActiveSupport::TimeZone[tz] ? tz : DEFAULT_TIME_ZONE
  end

  def handle_logo_removal
    return unless remove_logo == "1"

    logo.purge
    self.remove_logo = nil
  end

  def audit_label = name
end
