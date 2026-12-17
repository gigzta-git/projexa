# frozen_string_literal: true

module Admin
  # The trade's own costed, dated activities: they split the trade's total (never
  # going over it) and set its dates. Clients see them read-only, like the trade.
  class TradeActivitiesController < BaseController
    include LoadsTradePage

    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :set_trade
    before_action :set_activity, only: %i[ edit update destroy ]
    before_action :set_return_to, only: %i[ edit update ]
    before_action :require_project_editor

    def create
      @trade_activity = @trade.trade_activities.new(activity_params)
      if assign_amount(@trade_activity) && @trade_activity.save
        audit!(@trade_activity, :created)
        redirect_to after_change_path, notice: "Activity '#{@trade_activity.name}' added."
      else
        load_trade_page
        render "admin/trades/show", status: :unprocessable_entity
      end
    end

    def update
      @trade_activity.assign_attributes(activity_params)
      unless assign_amount(@trade_activity)
        render :edit, status: :unprocessable_entity
        return
      end

      if @trade_activity.save
        audit!(@trade_activity, :updated)
        redirect_to after_change_path, notice: "Activity '#{@trade_activity.name}' updated."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    def destroy
      name = @trade_activity.name
      audit!(@trade_activity, :deleted)
      @trade_activity.destroy!
      redirect_to after_change_path, notice: "Activity '#{name}' removed."
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = accessible_projects.find(params[:project_id])
    end

    def set_trade
      @trade = @project.trades.find(params[:trade_id])
    end

    def set_activity
      @trade_activity = @trade.trade_activities.find(params[:id])
    end

    def set_return_to
      @return_to = safe_return_to
    end

    # Where the change goes back to: the list the user opened the activity from
    # (discipline / trade disciplines) when it sent a return_to, otherwise the trade.
    def after_change_path
      safe_return_to || project_trade_path(@project, @trade)
    end

    # Only a local path from this app is accepted, so return_to cannot send the user
    # to another site.
    def safe_return_to
      path = params[:return_to].to_s
      return nil unless path.start_with?("/") && !path.start_with?("//") && !path.include?("\\")

      path
    end

    def activity_params
      params.require(:trade_activity).permit(:name, :starts_on, :finishes_on, :spread, :occurs_on)
    end

    # The form sends the cost as typed ("1,250,000"); parse it to cents here and let
    # the model validate it from there.
    def assign_amount(activity)
      raw = params.dig(:trade_activity, :amount)
      activity.amount = raw.to_s
      cents = MoneySplitter.to_cents(raw)
      if cents.nil?
        activity.errors.add(:base, "The cost could not be read — enter a number such as 1,250,000.")
        return false
      end

      activity.amount_cents = cents
      true
    end
  end
end
