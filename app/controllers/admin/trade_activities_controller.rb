# frozen_string_literal: true

module Admin
  # Linking a trade to the programme activities that produce it, by hand. Once a trade
  # has been curated by hand, its links are marked manual so a programme re-import
  # leaves that trade alone.
  class TradeActivitiesController < BaseController
    before_action :require_organization
    before_action :set_project
    before_action :set_trade

    def create
      activity = @project.activities.find(params[:activity_id])

      @trade.claim_manual_links!
      link = @trade.trade_activities.find_or_initialize_by(activity: activity)
      link.origin = "manual"
      link.save!
      @trade.apply_programme_dates!

      redirect_to admin_project_trade_path(@project, @trade),
                  notice: "Linked '#{activity.name}' — the trade's dates now come from its activities."
    end

    def destroy
      link = @trade.trade_activities.find(params[:id])
      name = link.activity.name

      @trade.claim_manual_links!
      link.destroy!
      dated = @trade.apply_programme_dates!

      redirect_to admin_project_trade_path(@project, @trade),
                  notice: dated ? "Unlinked '#{name}' — dates recalculated from the remaining activities." :
                                  "Unlinked '#{name}'. No activities left, so the dates stay as they were."
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = current_organization.projects.find(params[:project_id])
    end

    def set_trade
      @trade = @project.trades.find(params[:trade_id])
    end
  end
end
