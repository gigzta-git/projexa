# frozen_string_literal: true

require "test_helper"
require "stringio"

# The client-facing cash flow report: the FRM-013 Section 4 layout in a PDF, filled
# from the project's own numbers — baseline, delays and confirmed payment certificates.
class CashFlowReportTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Report job", client_name: "Sample Client",
                               currency: "AUD", data_date: Date.new(2027, 1, 15))
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 3, 31))
    @trade.set_cost!(amount_cents: 300_000_00)
  end

  def report_text(project = @project)
    pdf = CashFlowReport.new(project.reload).render
    assert pdf.start_with?("%PDF"), "a real PDF"
    PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n").gsub(/\s+/, " ")
  end

  test "the report follows the FRM-013 Section 4 sections" do
    text = report_text

    [
      "FRM-013 PM Report | Section 4 - Cashflow Management",
      "Project: Report job Client: Sample Client",
      "PROJECT DETAILS",
      "Reporting Period [month/year]",
      "Commencement Date",
      "Approved Revised Date for PC",
      "Total Project Duration (months) (C - B)",
      "Revised Contract Sum",
      "Progress Complete Based on Elapsed Time",
      "Time Remaining",
      "Progress Complete Based on Head Contract Certified Claims",
      "Cost Remaining",
      "Claim months - Commencement to Approved PC",
      "Months forecast after reporting period (Time Remaining + 15%, rounded up)",
      "CASHFLOW FORECAST SUMMARY",
      "FINANCIAL YEAR",
      "Forecast Previous Month",
      "Forecast Current Month",
      "Movement",
      "CURRENT MONTH PROGRESS CLAIM",
      "NET CASH POSITION",
      "GENERAL COMMENTS ON CASHFLOW",
      "CASHFLOW FORECAST",
      "TOTAL",
      "OK - Current Month cumulative forecast equals the Revised Contract Sum ($300,000.00)."
    ].uniq.each do |phrase|
      assert_includes text, phrase
    end
    assert_match(/FY26\/27/, text)
    assert_match(/Certified\/Forecast/, text)
  end

  test "without a payment certificate the report says so and shows no certificate appendix" do
    text = report_text

    assert_includes text, "No payment certificate has been imported - the forecast is the plan with recorded delays and approved additions/variations applied."
    assert_includes text, "No payment certificate imported yet."
    assert_includes text, "No payment certificate has been imported for this project"
    assert_not_includes text, "PAYMENT CERTIFICATES APPLIED"
    assert_includes text, "ADDITIONS AND VARIATIONS"
    assert_includes text, "No additions or variations recorded."
  end

  test "approved variations add to the forecast and the report appendix with a matching contract sum" do
    @project.project_variations.create!(description: "Extra facade glazing", amount_cents: 30_000_00,
                                        starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                                        effect: "extend_pc")
    text = report_text

    assert_includes text, "ADDITIONS AND VARIATIONS"
    assert_includes text, "Extra facade glazing"
    assert_includes text, "Extend PC Date"
    assert_includes text, "OK - Current Month cumulative forecast equals the Revised Contract Sum"
    assert_not_includes text, "WARNING - Current Month cumulative forecast"
    assert_includes text, "1 approved variation changes the forecast by +$30,000.00"
  end

  test "a confirmed payment certificate fills the claim, net position and appendix" do
    @project.payment_certificates.create!(
      number: 11, date_issued: Date.new(2027, 1, 10), reference_date: Date.new(2026, 12, 31),
      payment_due_on: Date.new(2027, 1, 21), claimed_cents: 31_000_00, assessed_cents: 30_000_00,
      previously_certified_cents: 60_000_00, assessed_to_date_cents: 90_000_00,
      contract_works_cents: 300_000_00, variations_cents: 0, contract_total_cents: 300_000_00,
      reasons: [ { "description" => "Pre-cast", "amount_cents" => -1_000_00, "reason" => "Unfixed materials not payable" } ],
      confirmed_at: Time.current
    )

    text = report_text

    assert_includes text, "Payment Schedule No. 11 confirmed: $30,000.00 assessed this claim against $31,000.00 claimed (difference -$1,000.00)."
    assert_includes text, "CURRENT MONTH PROGRESS CLAIM"
    assert_includes text, "Pre-cast: -$1,000.00 - Unfixed materials not payable"
    assert_includes text, "Certified Progress Claims Previous Month $60,000.00"
    assert_includes text, "Net Certified Position (C - D) $90,000.00"
    assert_includes text, "Cost Remaining 70.0% $210,000.00"
    assert_includes text, "PAYMENT CERTIFICATES APPLIED"
    assert_includes text, "Nov 2026" # reporting period from the certificate's reference date
    assert_match(/Certified/, text)
    assert_match(/Forecast \(PC\+\)/, text)
  end

  test "recorded delays are described in the comments and the appendix" do
    @project.delays.create!(kind: "weather", label: "March rain", starts_on: Date.new(2027, 2, 1),
                            finishes_on: Date.new(2027, 2, 28), days_lost: 5, scope: "project")

    text = report_text

    assert_includes text, "1 recorded delay event add 5 days"
    assert_includes text, "RECORDED DELAYS"
    assert_includes text, "March rain"
    assert_includes text, "TRADE DISCIPLINES"
  end
  test "an Extend PC Date variation moves the report's Approved Revised Date for PC; Hold leaves it" do
    @project.project_variations.create!(description: "Extended glazing", amount_cents: 20_000_00,
                                        starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 9, 30),
                                        effect: "hold_pc")
    text = report_text
    assert_includes text, "Approved Revised Date for PC"
    assert_match(/Approved Revised Date for PC\s+31 Mar 2027/, text, "Hold PC Date keeps the trade finish")
    refute_match(/Approved Revised Date for PC\s+30 Sep 2027/, text)

    @project.project_variations.first.update!(effect: "extend_pc")
    text = report_text
    assert_match(/Approved Revised Date for PC\s+30 Sep 2027/, text, "Extend PC Date moves the PC date")
  end

  test "the comments note whether all, some or none of the trades are dated from the programme" do
    concrete = @structure.trades.create!(name: "Concrete", starts_on: Date.new(2027, 1, 4),
                                         finishes_on: Date.new(2027, 3, 31))
    concrete.set_cost!(amount_cents: 100_000_00)

    text = report_text
    assert_includes text, "No trades are dated from the programme yet (2 trades carry money-derived dates)."

    activity = @project.activities.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                           finishes_on: Date.new(2027, 3, 31), position: 0)
    @trade.claim_manual_links!
    @trade.activity_links.create!(activity: activity, origin: "manual")
    @trade.apply_activity_dates!
    text = report_text
    assert_includes text, "1 of 2 trades are dated from the programme; the remaining 1 keep money-derived dates."

    concrete.activity_links.create!(activity: activity, origin: "manual")
    concrete.apply_activity_dates!
    text = report_text
    assert_includes text, "All 2 trades are dated from the programme."
  end
end
