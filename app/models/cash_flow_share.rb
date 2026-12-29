# frozen_string_literal: true

# One person's explicit access to somebody else's cash flow. Admins can see every
# cash flow already; a share is for a member or client who has access to the
# project but is not the owner.
class CashFlowShare < ApplicationRecord
  belongs_to :cash_flow
  belongs_to :user

  validates :user_id, uniqueness: { scope: :cash_flow_id }
  validate :user_has_project_access

  private

  def user_has_project_access
    return if cash_flow.blank? || user.blank?
    return if user.id == cash_flow.owner_id
    unless user.active?
      errors.add(:user, "must have an active account to be shared a cash flow")
      return
    end
    return if user.organization_id.present? && user.organization_id == cash_flow.project.organization_id

    errors.add(:user, "must belong to the cash flow's organization to be shared it")
  end
end
