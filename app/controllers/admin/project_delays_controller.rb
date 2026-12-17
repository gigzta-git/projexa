# frozen_string_literal: true

module Admin
  # Recorded delays: on the whole project (or one discipline) from the project page,
  # or against a single trade from that trade's page.
  class ProjectDelaysController < BaseController
    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :set_trade
    before_action :require_project_editor

    def create
      delay = @project.delays.new(delay_params)
      if @trade
        delay.trade = @trade
        delay.scope = "trade"
      end

      if delay.save
        redirect_to after_delay_path,
                    notice: "#{delay.kind_label} delay recorded: #{delay.days_label} — the forecast now reflects it."
      else
        redirect_to after_delay_path, alert: delay.errors.full_messages.to_sentence
      end
    end

    def destroy
      scope = @trade ? @project.delays.where(trade_id: @trade.id) : @project.delays
      delay = scope.find(params[:id])
      delay.destroy
      redirect_to after_delay_path, notice: "Delay removed — the forecast is back to the baseline."
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = accessible_projects.find(params[:project_id])
    end

    # Present when the form lives on a trade's own page: the delay is that trade's.
    def set_trade
      @trade = @project.trades.find(params[:trade_id]) if params[:trade_id].present?
    end

    # Back to the trade page a trade delay came from, or the project's delays panel —
    # inside the open cash flow view when one is remembered, else the project landing.
    def after_delay_path
      return project_trade_path(@project, @trade) if @trade

      if (cash_flow = remembered_cash_flow)
        project_cash_flow_path(@project, cash_flow, open: "delays", anchor: "delays")
      else
        project_path(@project)
      end
    end

    def delay_params
      params.require(:project_delay)
            .permit(:kind, :label, :starts_on, :finishes_on, :days_lost, :scope, :trade_discipline_id, :method)
    end
  end
end
