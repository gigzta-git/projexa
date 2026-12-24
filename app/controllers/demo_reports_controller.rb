# frozen_string_literal: true

# Public HTML sample reports linked from the landing page. They use fictional
# sample data and never expose a customer's project.
class DemoReportsController < ApplicationController
  skip_before_action :authenticate, :store_location
  before_action :require_html_format

  def cash_flow
    @data = DemoReportData.cash_flow
  end

  def monthly_forecast
  end

  def schedule_gantt
  end
end
