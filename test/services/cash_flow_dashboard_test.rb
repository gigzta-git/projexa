# frozen_string_literal: true

require "test_helper"

# The Cash flow control overview service: forecast vs contract sum, cumulative
# rows and lowest cash point, action list and recent changes.
class CashFlowDashboardServiceTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Dashboard #{SecureRandom.hex(3)}", currency: "AUD")
    @flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced",
                                        contingency_pct: 2.5, default: true)
    @structure = @project.trade_disciplines.find_by!(code: "structure")
  end

  def add_trade(project = @project, name: "Formwork", cents: 300_000_00, discipline: nil)
    trade = (discipline || project.trade_disciplines.find_by!(code: "structure")).trades.create!(
      name: name, starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 3, 31)
    )
    trade.set_cost!(amount_cents: cents)
    trade
  end

  def add_certificate(project = @project, number: 11, claimed: 100_000_00, assessed: 90_000_00, confirmed: true)
    project.payment_certificates.create!(
      number: number, date_issued: Date.new(2027, 1, 10), reference_date: Date.new(2026, 12, 31),
      payment_due_on: Date.new(2027, 1, 21), claimed_cents: claimed, assessed_cents: assessed,
      previously_certified_cents: 0, assessed_to_date_cents: assessed,
      contract_works_cents: 300_000_00, variations_cents: 0, contract_total_cents: 300_000_00,
      confirmed_at: confirmed ? Time.current : nil
    )
  end

  test "summarises the forecast against the revised contract sum and cumulative cash" do
    add_trade
    dashboard = CashFlowDashboard.new(@project.reload, cash_flow: @flow)

    assert_equal 307_500_00, dashboard.projected_total_cents
    assert_equal 300_000_00, dashboard.forecast_total_cents
    assert_equal 300_000_00, dashboard.revised_contract_sum_cents
    assert_equal 7_500_00, dashboard.variance_cents
    assert_equal [ Date.new(2027, 1, 1), Date.new(2027, 2, 1), Date.new(2027, 3, 1) ],
                 dashboard.cumulative_rows.map(&:month)
    assert_equal [ 100_000_00, 200_000_00, 300_000_00 ], dashboard.cumulative_rows.map(&:forecast_cents)
    assert_equal [ 100_000_00, 200_000_00, 300_000_00 ], dashboard.cumulative_rows.map(&:baseline_cents)
    assert_equal Date.new(2027, 1, 1), dashboard.lowest_row.month
    assert_equal 0, dashboard.peak_funding_cents
  end

  test "includes a negative variation in the contract sum and exposes peak funding" do
    @flow.update!(contingency_pct: 0)
    add_trade
    @project.project_variations.create!(description: "Credit", amount_cents: -360_000_00,
                                        starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 3, 31),
                                        effect: "hold_pc")
    dashboard = CashFlowDashboard.new(@project.reload, cash_flow: @flow)

    assert_equal(-60_000_00, dashboard.forecast_total_cents)
    assert_equal(-60_000_00, dashboard.revised_contract_sum_cents)
    assert_equal(-60_000_00, dashboard.projected_total_cents)
    assert_equal [ -20_000_00, -40_000_00, -60_000_00 ], dashboard.cumulative_rows.map(&:forecast_cents)
    assert_equal Date.new(2027, 3, 1), dashboard.lowest_row.month
    assert_equal(-60_000_00, dashboard.lowest_row.forecast_cents)
    assert_equal 60_000_00, dashboard.peak_funding_cents
    assert_equal 0, dashboard.variance_cents
  end

  test "actions call out certificate differences, drafts, undated trades and over-budget trades" do
    trade = add_trade
    add_certificate(number: 11, claimed: 100_000_00, assessed: 90_000_00, confirmed: true)
    add_certificate(number: 12, claimed: 20_000_00, assessed: 20_000_00, confirmed: false)
    dashboard = CashFlowDashboard.new(@project.reload, cash_flow: @flow)

    titles = dashboard.actions.map(&:title)
    assert_equal 3, titles.length
    assert_includes titles, "Follow up certificate 11"
    assert_includes titles, "1 draft certificate awaiting confirmation"
    assert_includes titles, "1 trade not dated from the programme"
    follow_up = dashboard.actions.first
    assert_equal @project.payment_certificates.find_by!(number: 11), @project.payment_certificates.find(follow_up.href.split("/").last)
    assert_includes follow_up.detail, "below claim"

    other = @org.projects.create!(name: "Budget dashboard #{SecureRandom.hex(3)}", currency: "AUD")
    other_flow = other.cash_flows.create!(name: "Balanced", default: true)
    other_trade = add_trade(other, name: "Painting", cents: 100_000_00)
    other_trade.update!(budget_cents: 50_000_00)
    other_dashboard = CashFlowDashboard.new(other.reload, cash_flow: other_flow)
    assert_includes other_dashboard.actions.map(&:title), "1 trade over budget"
    assert_includes other_dashboard.actions.map(&:title), "1 trade not dated from the programme"
    assert trade.persisted?
  end

  test "recent changes list the latest delays, variations and confirmed certificates" do
    add_trade
    delay = @project.delays.create!(kind: "weather", label: "March rain", starts_on: Date.new(2027, 2, 1),
                                    finishes_on: Date.new(2027, 2, 28), days_lost: 5, scope: "project", method: "stretch")
    delay.update_columns(updated_at: 3.days.ago)
    variation = @project.project_variations.create!(description: "Extra glazing", amount_cents: 30_000_00,
                                                    starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                                                    effect: "hold_pc")
    variation.update_columns(updated_at: 1.day.ago)
    certificate = add_certificate(number: 11, claimed: 100_000_00, assessed: 90_000_00)
    certificate.update_columns(confirmed_at: 2.days.ago)
    dashboard = CashFlowDashboard.new(@project.reload, cash_flow: @flow)

    changes = dashboard.recent_changes
    assert_equal [ "Variation", "Certificate", "Delay" ], changes.map(&:kind)
    assert_equal "Extra glazing", changes.first.title
    assert_equal "+$30,000.00", changes.first.badge
    assert_equal "−$10,000.00", changes.second.badge
    assert_equal "March rain", changes.third.title
    assert_equal "5 days", changes.third.badge
  end
end
