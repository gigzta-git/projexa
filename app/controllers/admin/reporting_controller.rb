# frozen_string_literal: true

module Admin
  # The project's reporting section: generated documents and report graphs, each
  # graph carrying its own outputs. Clients can open the reports and download them.
  class ReportingController < BaseController
    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :set_cash_flow

    def show
      remember_cash_flow(@cash_flow) if @cash_flow
      @timeframe = Reporting::Timeframe.from_params(params)
      @result = CashFlowForecast.new(@project).call
      @reports = reports
      @charts = Reporting::ChartRegistry.all(@project, cash_flow: @cash_flow, timeframe: @timeframe, result: @result)
    end

    def output
      timeframe = Reporting::Timeframe.from_params(params)
      result = CashFlowForecast.new(@project).call
      chart = Reporting::ChartRegistry.find(params[:chart_key], @project, cash_flow: @cash_flow,
                                                                       timeframe: timeframe, result: result)
      output = Reporting::OutputRegistry.fetch(params[:output])
      unless chart && output&.server? && chart.output_formats.include?(output.key)
        raise ActiveRecord::RecordNotFound, "Unknown report output"
      end

      send_data output.renderer.call(chart),
                filename: chart.filename(output.key),
                type: output.mime_type,
                disposition: "attachment"
    end

    private

    def reports
      return [] unless @cash_flow

      [
        {
          key: "cash_flow_pdf",
          title: "Cash flow PDF",
          description: "FRM-013 PM Report — Section 4: Cashflow Management (A4 portrait PDF)",
          hint: "#{@cash_flow.name} · #{@cash_flow.stance_label} cash flow",
          action: "Open Cash flow PDF",
          path: document_project_cash_flow_path(@project, @cash_flow, format: :pdf)
        }
      ]
    end

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = accessible_projects.find(params[:id])
    end

    def set_cash_flow
      @cash_flow = current_cash_flow
    end
  end
end
