# frozen_string_literal: true

module Admin
  # The organization's audit trail, searchable by person, kind and date: who
  # changed which record, and when.
  #
  # Sign-ins are not recorded here, so nothing pretends to be a complete security log.
  class ActivityController < BaseController
    include Paginatable

    def index
      @users = scope_to_organization(User.all).order(:username)
      @kinds = AuditEvent::KINDS

      scope = events
      scope = scope.where(user_id: params[:user_id]) if params[:user_id].present?
      scope = scope.where(kind: params[:kind]) if params[:kind].present?
      scope = scope.where(created_at: from_date.beginning_of_day..) if from_date
      scope = scope.where(created_at: ..to_date.end_of_day) if to_date

      @pagy, @events = pagy(scope.includes(:user, :auditable), page_key: "activity_page")
    end

    private

    # Scoped to the organization through the people who acted: an audit row belongs to
    # whoever did the thing, so a tenant never sees another tenant's activity. Events
    # with no actor are still theirs when the record is the organization itself —
    # nobody pressed anything.
    def events
      user_ids = scope_to_organization(User.all).select(:id)
      AuditEvent.where(user_id: user_ids)
                .or(AuditEvent.where(auditable_type: "Organization", auditable_id: organization&.id))
                .newest_first
    end

    def organization
      Current.user.organization
    end

    def from_date = parse_date(params[:from])
    def to_date = parse_date(params[:to])

    def parse_date(value)
      Date.parse(value.to_s)
    rescue ArgumentError, TypeError
      nil
    end
  end
end
