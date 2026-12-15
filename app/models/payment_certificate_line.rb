# frozen_string_literal: true

# One line of a payment certificate's Schedule of Values (a trade, or a certificate-only
# line such as the aggregate variations or the margin). Mapped to the project's trade
# when the name lines up; an unmatched line is still shown, never dropped.
class PaymentCertificateLine < ApplicationRecord
  belongs_to :payment_certificate, inverse_of: :lines
  belongs_to :trade, optional: true

  scope :ordered, -> { order(:position, :id) }

  validates :description, presence: true

  def matched? = trade_id.present?
end
