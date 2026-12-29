class User < ApplicationRecord
  include ImageValidatable
  validates_image :avatar

  # The platform owner (super_admin) belongs to no organization and is seeded once.
  # An organization's admin manages that organization's people. A member works inside
  # the projects shared with them; a client sees those projects read-only and may
  # upload and confirm payment certificates.
  enum :role, { admin: 1, super_admin: 2, member: 3, client: 4 }, default: :member

  # Login tenant. super_admins belong to no organization; admins and members must
  # belong to one.
  belongs_to :organization, optional: true

  has_many :sessions, dependent: :destroy

  # Where this person was last working: sign-in and "/" take them back there.
  belongs_to :last_project, class_name: "Project", optional: true

  # Members and clients only ever open the projects an admin has shared with them.
  has_many :project_memberships, dependent: :destroy
  has_many :shared_projects, through: :project_memberships, source: :project
  has_many :owned_cash_flows, class_name: "CashFlow", foreign_key: :owner_id, dependent: :destroy
  has_many :cash_flow_shares, dependent: :destroy
  has_many :shared_cash_flows, through: :cash_flow_shares, source: :cash_flow

  # Served as uploaded (the browser downscales avatars before upload, see
  # avatar_preview_controller.js) — no server-side derivatives, so the app needs
  # no native image library.
  has_one_attached :avatar

  has_secure_password validations: false

  attr_accessor :password_challenge
  # Set by the password-RESET flow (forgotten password), where the user cannot
  # supply their current password because they don't know it. A normal password
  # change (PasswordsController) leaves this false, so the current password is
  # always required.
  attr_accessor :via_password_reset

  # Set by the admin screens, which change someone else's password or email and
  # therefore cannot supply that person's current password. Never read from
  # params, so a crafted form can't switch the requirement off.
  attr_accessor :changed_by_administrator

  # Set when a signed-in member gives an email address in order to receive a
  # password link: the session proves who they are and no password is set here,
  # so the current-password challenge does not apply to attaching that email.
  attr_accessor :adding_email_for_password_link

  attr_accessor :remove_avatar

  # Tenant membership rules:
  #  - super_admin: platform owner, must NOT belong to an organization, only one allowed
  #  - admin / member: must belong to an organization
  validates :organization, presence: true, unless: :super_admin?
  validate :super_admin_has_no_organization, if: :super_admin?
  validate :only_one_super_admin, if: :super_admin?

  # A new password may only be set by supplying the current one — unless this is a
  # reset link, which proves possession of the email instead.
  validate :validate_password_challenge, on: :update, if: -> { password_challenge.present? }
  validates :password_challenge, presence: true, on: :update,
            if: -> { password_digest_changed? && !via_password_reset && !changed_by_administrator }
  validates :password_challenge, presence: true, on: :update,
            if: -> { email_changed? && password_digest.present? && !via_password_reset && !changed_by_administrator && !adding_email_for_password_link }
  # An invited user has no password until they accept the invitation.
  validates :password, presence: true, on: :create, unless: :invited?
  validates :password, length: { minimum: 6 }, allow_blank: true
  validates :password, confirmation: true, allow_blank: true

  # Email is optional. When present it must be unique and well-formed. Blank
  # emails are normalized to NULL (see below) so multiple users may have none.
  validates :email, uniqueness: { allow_nil: true }, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validates :username, presence: true, length: { maximum: 20 },
                       format: { with: /\A[a-zA-Z0-9_\.]+\z/, message: "can only contain letters, numbers, underscores, and dots" },
                       uniqueness: {
                         case_sensitive: false,
                         # Names the value: this error usually shows up when only a role
                         # was changed, and the clash is with a *different* account.
                         message: ->(_object, data) { "\u2018#{data[:value]}\u2019 is already used by another account" }
                       }

  # Normalize blank emails to nil so the unique index treats "no email" as
  # NULL (allowing many) rather than colliding empty strings.
  normalizes :email, with: -> { _1.strip.downcase.presence }
  normalizes :username, with: -> { _1.strip.gsub(/\s+/, "_") }

  # Seven days to accept an invitation: long enough for a slow inbox, short
  # enough that a leaked link stops working.
  generates_token_for :invitation, expires_in: 7.days do
    invited_at&.to_i
  end

  # Salted with whole seconds, not the raw timestamp: a token round-trips its value
  # through a fractional-second serialisation, which never matches the database's
  # microseconds and would make every link look expired.
  generates_token_for :email_verification, expires_in: 7.days do
    email_verification_required_at&.to_i
  end

  generates_token_for :password_reset, expires_in: 20.minutes do
    password_salt&.last(10)
  end

  before_validation :generate_username, on: :create
  # Purging an avatar is destructive and cannot be undone, so it must happen
  # only once the record has actually saved — not before validation, where a
  # later validation failure would leave the user without their image.
  after_save :handle_avatar_removal

  after_update if: :password_digest_previously_changed? do
    sessions.where.not(id: Current.session).delete_all
  end

  MAX_USERNAME_LENGTH = 20

  # An active account has accepted its invitation / holds a password. Invited
  # accounts are pending until they accept, so they cannot be added to projects
  # or chosen as recipients/sharing targets.
  scope :active, -> { where.not(password_digest: nil) }

  def active? = password_digest.present?

  # --- Roles ---------------------------------------------------------------

  # Can this user reach the admin area at all? Both an organization's admin and
  # the platform super_admin can.
  def staff?
    admin? || super_admin?
  end

  # Every project this person may open: the organization's whole list for an admin,
  # the shared ones for a member or client, none for the platform super admin.
  def accessible_projects
    return Project.none if organization_id.blank?
    return organization.projects if staff?

    Project.where(id: shared_projects.select(:id))
           .or(Project.where(id: CashFlow.visible_to(self).select(:project_id)))
           .distinct
  end

  def accessible_project?(project)
    return false unless project && organization_id.present? && project.organization_id == organization_id
    return true if staff?
    return true if project_memberships.exists?(project_id: project.id)

    CashFlow.visible_to(self).where(project_id: project.id).exists?
  end

  # A member or client who can open at least one project/cash flow — the people who
  # work inside Projects and Trade disciplines instead of the admin screens.
  def project_access?
    member_or_client? && accessible_projects.exists?
  end

  # Members and clients are both given projects by an admin, and both use the emailed
  # password-link flow instead of a password form. Members edit those projects; clients
  # see them read-only.
  def member_or_client?
    member? || client?
  end

  # Human-friendly role for badges/summaries.
  def role_labels
    [ super_admin? ? "Super Admin" : role.to_s.titleize ]
  end

  # --- Invitations and email verification ----------------------------------

  # Invited but not yet accepted: no password, and nothing to sign in with.
  def invited? = invited_at.present? && password_digest.blank?

  # A self-serve sign-up cannot be saved without an address; an administrator adding
  # someone can leave it blank, as they always could.
  validate :email_required_for_self_serve

  def email_verification_pending? = email_verification_required_at.present? && email_verified_at.blank?
  def email_verified? = !email_verification_pending?

  def email_required_for_self_serve
    return unless email_verification_required_at.present?
    return if email.present?

    errors.add(:email, "is required to confirm your account")
  end

  def verify_email! = update!(email_verified_at: Time.current, email_verification_required_at: nil)

  # The sign-up path calls this: prove the address before the account is worth anything.
  def require_email_verification!
    update!(email_verification_required_at: Time.current, email_verified_at: nil)
  end

  # Send the invitation again. `invited_at` is what the token is signed with, so
  # refreshing it restarts the seven days and makes any older link stop working.
  def send_invitation!(invited_by: nil)
    update!(invited_at: Time.current)
    InvitationMailer.invite(self, invited_by: invited_by).deliver_later
  end

  # Accepting sets the password and clears the pending flag.
  def accept_invitation!(attributes = {})
    assign_attributes(attributes)
    # The invitation token proves control of the email, exactly as a reset link
    # does — so no current password is required for the first one.
    self.via_password_reset = true
    self.invited_at = nil
    save!
  end

  def handle_avatar_removal
    return unless remove_avatar == "1"

    avatar.purge
    self.remove_avatar = nil
  end

  # What the audit trail prints for this person.
  def audit_label = username

  # --- Two-factor authentication (TOTP) ---------------------------------------

  # Super admins must always use 2FA. Org admins and members can opt in from
  # account settings, and an organization can require it for every admin,
  # member and client in its account.
  def two_factor_required?
    super_admin? || organization&.require_two_factor?
  end

  def two_factor_enabled?
    two_factor_enabled_at.present? && two_factor_secret.present?
  end

  def two_factor_secret
    Projexa::SecretBox.decrypt(two_factor_secret_ciphertext)
  end

  def two_factor_secret=(value)
    self.two_factor_secret_ciphertext = Projexa::SecretBox.encrypt(value)
  end

  def two_factor_recovery_codes
    Projexa::SecretBox.decrypt(two_factor_recovery_codes_ciphertext)
  end

  def two_factor_recovery_codes=(value)
    self.two_factor_recovery_codes_ciphertext = Projexa::SecretBox.encrypt(value)
  end

  def ensure_two_factor_secret!
    return two_factor_secret if two_factor_secret.present?

    self.two_factor_secret = ROTP::Base32.random_base32(32)
    save!
    two_factor_secret
  end

  def two_factor_provisioning_uri
    ROTP::TOTP.new(two_factor_secret, issuer: "DoshDeck").provisioning_uri(email.presence || username)
  end

  def verify_otp_code(code)
    return nil if code.blank? || two_factor_secret.blank?

    timestamp = totp.verify(code.to_s.gsub(/\s+/, ""), drift_ahead: 30, drift_behind: 30,
                                                          after: two_factor_last_used_at)
    return nil unless timestamp

    update_column(:two_factor_last_used_at, Time.zone.at(timestamp))
    timestamp
  end

  def verify_second_factor(code)
    normalized = code.to_s.strip
    if normalized.match?(/\A\d{6}\z/)
      verify_otp_code(normalized)
    else
      use_recovery_code(normalized)
    end
  end

  def enable_two_factor!
    codes = Array.new(8) { SecureRandom.hex(4).upcase.scan(/.{4}/).join("-") }
    records = codes.map do |code|
      salt = SecureRandom.hex(16)
      { "salt" => salt, "digest" => OpenSSL::Digest::SHA256.hexdigest("#{salt}#{normalize_recovery_code(code)}") }
    end
    update!(two_factor_enabled_at: Time.current, two_factor_recovery_codes: records.to_json)
    codes
  end

  def use_recovery_code(code)
    normalized = normalize_recovery_code(code)
    return false if normalized.blank?

    records = JSON.parse(two_factor_recovery_codes.presence || "[]")
    index = records.index do |record|
      ActiveSupport::SecurityUtils.secure_compare(
        record["digest"].to_s,
        OpenSSL::Digest::SHA256.hexdigest("#{record['salt']}#{normalized}")
      )
    end
    return false unless index

    records.delete_at(index)
    update_column(:two_factor_recovery_codes_ciphertext, Projexa::SecretBox.encrypt(records.to_json))
    true
  end

  private

  def totp
    ROTP::TOTP.new(two_factor_secret, issuer: "DoshDeck")
  end

  def normalize_recovery_code(code)
    code.to_s.strip.upcase.delete("-").delete(" ")
  end


  def super_admin_has_no_organization
    errors.add(:organization, "must be blank for a super admin") if organization_id.present?
  end

  def only_one_super_admin
    scope = User.where(role: :super_admin)
    scope = scope.where.not(id: id) if persisted?
    errors.add(:role, "super admin already exists; only one is allowed") if scope.exists?
  end

  def validate_password_challenge
    # Presence is enforced by the `validates :password_challenge, presence: true`
    # above; skip the digest comparison when it is blank so we don't add a
    # confusing second error on the same field.
    return if password_challenge.blank?

    # If password is being changed, password_digest is already updated.
    # We must check the challenge against the OLD digest.
    digest_to_check = password_digest_changed? ? password_digest_was : password_digest
    return unless digest_to_check

    unless BCrypt::Password.new(digest_to_check) == password_challenge
      errors.add(:password_challenge, "is invalid")
    end
  end

  def generate_username
    return if username.present?

    # Derive a valid base from the email local-part: keep only allowed chars
    # (letters, numbers, underscore, dot) and cap at the username length limit.
    base = email.to_s.split("@").first.to_s.gsub(/[^a-zA-Z0-9_\.]/, "")
    base = "user" if base.blank? # local-part was all symbols
    base = base[0, MAX_USERNAME_LENGTH]

    candidate = base
    count = 1
    # Case-insensitive, matching the uniqueness validation: `User.exists?` alone would
    # hand back a candidate that validation then rejects ("already been taken").
    while User.where("lower(username) = ?", candidate.downcase).exists?
      suffix = count.to_s
      candidate = base[0, MAX_USERNAME_LENGTH - suffix.length] + suffix
      count += 1
    end

    self.username = candidate
  end
end
