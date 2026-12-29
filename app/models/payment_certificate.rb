# frozen_string_literal: true

# A payment schedule / certificate received on a project (the assessor's answer to a
# progress claim). It is a fact, like a recorded delay: the certified amounts to date
# are actuals, and the remaining contract value is re-forecast from it.
class PaymentCertificate < ApplicationRecord
  belongs_to :cash_flow
  belongs_to :progress_claim, optional: true
  belongs_to :imported_by, class_name: "User", optional: true
  has_many :lines, class_name: "PaymentCertificateLine", dependent: :destroy, inverse_of: :payment_certificate

  # The payment schedule PDF this certificate was imported from, kept for the audit trail.
  has_one_attached :document

  after_commit :clear_project_summary

  validates :number, presence: true, numericality: { only_integer: true, greater_than: 0 },
                     uniqueness: { scope: :cash_flow_id }
  validates :date_issued, :reference_date, :payment_due_on, presence: true
  validates :claimed_cents, :assessed_cents, :assessed_to_date_cents, :contract_total_cents,
            numericality: { only_integer: true }

  # The latest certificate is the one that anchors the forecast; older ones are kept
  # so the certified history and the audit trail are complete. Only confirmed
  # certificates count: one uploaded for review is a draft until someone confirms it.
  scope :latest_first, -> { order(payment_due_on: :desc, reference_date: :desc, number: :desc, id: :desc) }
  scope :confirmed, -> { where.not(confirmed_at: nil) }

  def project = cash_flow&.project

  def confirmed? = confirmed_at.present?
  def draft? = confirmed_at.nil?

  def label = "Payment Schedule No. #{number}"
  def audit_label = label

  def difference_cents = assessed_cents - claimed_cents

  # Contract value still to come after what has been certified to date.
  def remaining_cents = [ contract_total_cents - assessed_to_date_cents, 0 ].max

  # Days from the reference date to payment — the assessor's schedule shows both.
  def due_month = payment_due_on.beginning_of_month

  # The report attached at import; built on the spot for a certificate imported
  # before reports were stored.
  def report_data
    report.presence || PaymentCertificateReport.build(self)
  end

  private

  def clear_project_summary
    CashFlow.clear_summary_for!(cash_flow_id)
  end
end
