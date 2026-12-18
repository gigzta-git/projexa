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
    return if user.member_or_client? && user.project_memberships.exists?(project_id: cash_flow.project_id)

    errors.add(:user, "must have access to the project to be shared a cash flow")
  end
end
