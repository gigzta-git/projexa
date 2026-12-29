# frozen_string_literal: true

# A contractor's progress claim workbook uploaded to a project. Once confirmed it
# reduces forecast cash from the claim month forward by the uncertified "This Month
# Claim" values. When a payment certificate covering that claim is confirmed, the
# claim is marked certified and the certificate drives the forecast instead.
class ProgressClaim < ApplicationRecord
  ORIGINS = %w[imported generated].freeze

  belongs_to :cash_flow
  belongs_to :imported_by, class_name: "User", optional: true
  has_many :payment_certificates, dependent: :nullify
  belongs_to :certified_by_certificate, class_name: "PaymentCertificate", optional: true
  has_many :lines, class_name: "ProgressClaimLine", dependent: :destroy, inverse_of: :progress_claim

  has_one_attached :document

  after_commit :clear_project_summary

  validates :number, presence: true, numericality: { only_integer: true, greater_than: 0 },
                     uniqueness: { scope: :cash_flow_id }
  validates :origin, inclusion: { in: ORIGINS }
  validates :reference_date, presence: true
  validates :contract_works_cents, :variations_cents, :contract_total_cents,
            :claimed_to_date_cents, :previously_approved_cents, :this_month_claim_cents,
            numericality: { only_integer: true }

  scope :imported_origin, -> { where(origin: "imported") }
  scope :generated, -> { where(origin: "generated") }
  scope :latest_first, -> { order(reference_date: :desc, number: :desc, id: :desc) }
  scope :confirmed, -> { where.not(confirmed_at: nil) }
  scope :drafts, -> { where(confirmed_at: nil) }
  scope :uncertified, -> { confirmed.where(certified_at: nil) }
  scope :applied_uncertified, -> { uncertified.order(:reference_date, :number, :id) }

  def project = cash_flow&.project

  def generated? = origin == "generated"
  def imported? = origin == "imported"
  def issued? = generated? && issued_at.present?
  def editable? = generated? && draft?
  def label = "Progress Claim No. #{number}"
  def audit_label = label
  def draft? = confirmed_at.nil?
  def confirmed? = confirmed_at.present?
  def certified? = certified_at.present?
  def claim_month = reference_date.beginning_of_month
  def status_label
    if generated?
      return "Draft" if draft?
      return "Certified" if certified?
      return "Issued" if issued?

      "Uncertified"
    else
      draft? ? "Draft" : (certified? ? "Certified" : "Uncertified")
    end
  end

  def covered_by_certificate?(certificate)
    return false unless certificate

    number <= certificate.number || reference_date <= certificate.reference_date
  end

  def matched_this_month_cents
    lines.sum { |line| line.trade_id.present? ? line.this_month_claim_cents.to_i : 0 }
  end

  def unmatched_this_month_cents
    lines.sum { |line| line.trade_id.nil? ? line.this_month_claim_cents.to_i : 0 }
  end

  # Certified value on this claim's corresponding payment certificate (if any).
  def certified_cents
    return 0 unless certified? && certified_by_certificate

    certified_by_certificate.assessed_cents.to_i
  end

  # Portion of this month's claim not yet certified: the full claim while it is
  # uncertified, or the gap between the claim and a lower assessed certificate.
  def uncertified_cents
    return 0 unless confirmed?

    [ this_month_claim_cents.to_i - certified_cents, 0 ].max
  end

  # Marks confirmed uncertified claims covered by a newly confirmed payment
  # certificate as certified. Idempotent; returns the claims it changed.
  def self.certify_covered_by!(project: nil, certificate:, cash_flow: nil)
    owner = cash_flow || certificate.cash_flow || project&.plan_cash_flow
    target_claim_id = certificate.progress_claim_id || 0
    claims = owner.progress_claims.confirmed
                    .where(certified_at: nil)
                    .where("number <= ? OR reference_date <= ? OR id = ?",
                           certificate.number, certificate.reference_date, target_claim_id)
                    .to_a
    claims.each do |claim|
      claim.update!(certified_at: Time.current, certified_by_certificate: certificate)
      AuditEvent.record!(auditable: claim, kind: "certified", metadata: {
        number: claim.number,
        certificate_number: certificate.number
      })
    end
    claims
  end

  # If a confirmed certificate is removed, claims it certified become uncertified
  # again so their reduction returns to the forecast.
  def self.release_certificate!(certificate)
    claims = certificate.cash_flow.progress_claims.where(certified_by_certificate_id: certificate.id).to_a
    return [] if claims.empty?

    certificate.cash_flow.progress_claims.where(id: claims.map(&:id)).update_all(
      certified_at: nil, certified_by_certificate_id: nil, updated_at: Time.current
    )
    CashFlow.clear_summary_for!(certificate.cash_flow_id)
    claims
  end

  private

  def clear_project_summary
    CashFlow.clear_summary_for!(cash_flow_id)
  end
end
