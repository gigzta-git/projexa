# frozen_string_literal: true

module Admin
  # Linking a trade to the programme activities that produce it, by hand. Once a trade
  # has been curated by hand, its links are marked manual so a programme re-import
  # leaves that trade alone.
  class ActivityLinksController < BaseController
    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :set_trade
    before_action :require_project_editor

    def create
      activity = @project.activities.find(params[:activity_id])

      @trade.claim_manual_links!
      link = @trade.activity_links.find_or_initialize_by(activity: activity)
      link.origin = "manual"
      link.save!
      @trade.apply_activity_dates!

      redirect_to after_change_path,
                  notice: "Linked '#{activity.name}' — the trade's dates now come from its activities."
    end

    def destroy
      link = @trade.activity_links.find(params[:id])
      name = link.activity.name

      @trade.claim_manual_links!
      link.destroy!
      dated = @trade.apply_activity_dates!

      redirect_to after_change_path,
                  notice: dated ? "Unlinked '#{name}' — dates recalculated from the remaining activities." :
                                  "Unlinked '#{name}'. No activities left, so the dates stay as they were."
    end

    private

    def after_change_path
      path = params[:return_to].to_s
      path = project_trade_disciplines_path(@project) unless path.start_with?("/") && !path.start_with?("//") && !path.include?("\\")
      uri = URI.parse(path)
      query = Rack::Utils.parse_nested_query(uri.query)
      query["open_trade"] = @trade.id
      uri.query = query.to_query
      uri.to_s
    rescue URI::InvalidURIError
      project_trade_disciplines_path(@project, open_trade: @trade.id)
    end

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
  end
end
