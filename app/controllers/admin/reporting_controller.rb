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

    def report
      remember_cash_flow(@cash_flow) if @cash_flow
      @report_key = params[:report_key].to_s
      @timeframe = Reporting::Timeframe.from_params(params)
      @result = CashFlowForecast.new(@project).call
      if @report_key == "cash_flow"
        @report_title = "Cash flow report"
        @report_description = "FRM-013 PM Report — Section 4: Cashflow Management"
        if @cash_flow
          @cash_flow_report = CashFlowReport.new(@project, cash_flow: @cash_flow, result: @result)
          @cash_flow_data = @cash_flow_report.html_data
          @download_path = document_project_cash_flow_path(@project, @cash_flow, format: :pdf)
        end
      else
        @chart = Reporting::ChartRegistry.find(@report_key, @project, cash_flow: @cash_flow,
                                                                   timeframe: @timeframe, result: @result)
        raise ActiveRecord::RecordNotFound unless @chart && @chart.output_formats.include?(:pdf)

        @report_title = @chart.title
        @report_description = @chart.description
        @download_path = reporting_output_project_path(@project, chart_key: @chart.key, output: :pdf,
                                                                 **@timeframe.query_params)
      end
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
