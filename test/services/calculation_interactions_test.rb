# frozen_string_literal: true

require "test_helper"

# One project exercises the whole calculation stack together: a recorded delay, two
# variations (an addition and a credit), a confirmed payment certificate and an inline
# monthly edit that pushes a trade over its budget. Every month/user-visible total must
# reconcile after all of them.
class CalculationInteractionsTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Interaction calc #{SecureRandom.hex(3)}",
                               currency: "AUD", working_days: [ 1, 2, 3, 4, 5 ])
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @formwork = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                          finishes_on: Date.new(2027, 6, 30))
    @formwork.set_cost!(amount_cents: 600_000_00) # 100k Jan-Jun, budget 600k
    @concrete = @structure.trades.create!(name: "Concrete", starts_on: Date.new(2027, 1, 4),
                                          finishes_on: Date.new(2027, 6, 30))
    @concrete.set_cost!(amount_cents: 300_000_00) # 50k Jan-Jun, budget 300k
  end

  def forecast = CashFlowForecast.new(@project.reload).call

  test "delay + variations + confirmed certificate + inline edit reconcile to the cent" do
    # 1. A five-day stretch delay in February reshapes the trades' cash.
    @project.delays.create!(kind: "weather", label: "February rain", starts_on: Date.new(2027, 2, 1),
                            finishes_on: Date.new(2027, 2, 28), days_lost: 5, scope: "project", method: "stretch")
    # 2. An addition over Mar-May plus a single-month credit.
    @project.project_variations.create!(description: "Extra facade glazing", amount_cents: 85_000_00,
                                        starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 5, 31),
                                        effect: "extend_pc")
    @project.project_variations.create!(description: "Omitted joinery", amount_cents: -10_000_00,
                                        starts_on: Date.new(2027, 4, 1), finishes_on: Date.new(2027, 4, 30),
                                        effect: "hold_pc")
    # 3. A confirmed certificate whose contract total is 950k.
    @project.payment_certificates.create!(
      number: 11, date_issued: Date.new(2027, 3, 10), reference_date: Date.new(2027, 2, 28),
      payment_due_on: Date.new(2027, 3, 21), claimed_cents: 200_000_00, assessed_cents: 200_000_00,
      previously_certified_cents: 100_000_00, assessed_to_date_cents: 300_000_00,
      contract_works_cents: 950_000_00, variations_cents: 0, contract_total_cents: 950_000_00,
      confirmed_at: Time.current
    )
    # 4. An inline monthly edit: Formwork Feb 100k → 120k, over its 600k budget.
    @formwork.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 120_000_00)

    result = forecast
    baseline_total = 920_000_00 # 600k Formwork + 20k edit + 300k Concrete
    variation_total = 75_000_00 # 85k addition − 10k credit
    contract_total = 950_000_00

    assert @formwork.reload.over_budget?
    assert_equal 20_000_00, @formwork.over_budget_cents
    assert @concrete.reload.over_budget? == false

    assert_equal baseline_total, result.baseline_total_cents
    assert_equal baseline_total, result.baseline_by_month.values.sum
    assert_equal variation_total, result.variation_total_cents
    assert_equal 950_000_00 + variation_total, result.forecast_total_cents,
                 "forecast total ties to the certificate contract total plus the project variations"
    assert_equal result.forecast_total_cents, result.forecast_by_month.values.sum
    assert_equal 300_000_00, result.certified_total_cents
    assert_equal result.forecast_total_cents - 300_000_00, result.remaining_after_certificates_cents
    assert_equal result.months.sort, result.forecast_by_month.keys.sort

    # Variation spread: 85k over three months + the April credit, rounded exactly.
    assert_equal 75_000_00, result.variation_by_month.values.sum
    assert_equal MoneySplitter.allocate(85_000_00, [ 1.0, 1.0, 1.0 ]).each_with_index.to_h { |cents, i| [ Date.new(2027, 3 + i, 1), cents ] }
                         .merge(Date.new(2027, 4, 1) => MoneySplitter.allocate(85_000_00, [ 1.0, 1.0, 1.0 ])[1] - 10_000_00)
                         .reject { |_, cents| cents.zero? },
                 result.variation_by_month

    # ProjectForecast: variations are committed and carry the stance's allowance.
    projected = ProjectForecast.for(@project.reload, result: result, side: :forecast)
    assert_equal result.forecast_total_cents, projected.committed_cents
    assert_equal (projected.committed_cents * 2.5 / 100).round, projected.contingency_cents
    assert_equal projected.committed_cents + projected.contingency_cents, projected.projected_cents

    # The report still ties out (OK banner, no warning) and carries both sections.
    pdf = CashFlowReport.new(@project.reload).render
    text = PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n").gsub(/\s+/, " ")
    assert_includes text, "OK - Current Month cumulative forecast equals the Revised Contract Sum ($1,025,000.00)."
    assert_not_includes text, "WARNING - Current Month cumulative forecast"
    assert_includes text, "ADDITIONS AND VARIATIONS"
    assert_includes text, "PAYMENT CERTIFICATES APPLIED"
    assert_includes text, "RECORDED DELAYS"
  end
end
