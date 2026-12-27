# frozen_string_literal: true

require "test_helper"

# Uncertified progress claims reduce matched trades' forecast from the claim month
# forward without touching certified actual months or baseline.
class ProgressClaimForecastTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Claim forecast #{SecureRandom.hex(3)}")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @periods = {}
    (Date.new(2027, 1, 1)..Date.new(2027, 6, 1)).step(1.month) do |date|
      @periods[date] = @project.project_periods.create!(starts_on: date)
    end
    @formwork = monthly_trade("Formwork", 100_000_00)
    @concrete = monthly_trade("Concrete", 50_000_00)
  end

  def monthly_trade(name, cents)
    trade = @structure.trades.create!(name: name, starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 6, 30))
    @periods.each_value do |period|
      trade.trade_costs.create!(basis: "monthly", project_period: period, amount_cents: cents)
    end
    trade
  end

  def claim(number: 12, reference_date: Date.new(2027, 3, 31), confirmed: true, certified: false)
    @project.progress_claims.create!(
      number: number, reference_date: reference_date, payment_due_on: reference_date + 21.days,
      confirmed_at: confirmed ? Time.current : nil,
      certified_at: certified ? Time.current : nil
    )
  end

  def forecast = CashFlowForecast.new(@project.reload).call

  def month_totals(series_list)
    totals = Hash.new(0)
    series_list.each { |series| series.each { |month, cents| totals[month] += cents.to_i } }
    totals
  end

  test "a draft progress claim does not change the forecast" do
    draft = claim(confirmed: false)
    draft.lines.create!(trade: @formwork, description: "Formwork", this_month_claim_cents: 250_000_00)

    result = forecast

    assert_not result.progress_claims?
    assert_equal 900_000_00, result.forecast_total_cents
    assert_equal 0, result.uncertified_progress_claim_total_cents
  end

  test "a confirmed uncertified claim displays the claimed amount in the claim month for each trade" do
    claim.lines.create!(trade: @formwork, description: "Formwork", this_month_claim_cents: 40_000_00,
                        position: 0)

    result = forecast
    row = result.rows.find { |entry| entry.trade.id == @formwork.id }
    peer = result.rows.find { |entry| entry.trade.id == @concrete.id }

    assert result.progress_claims?
    assert_equal 100_000_00, row.forecast[Date.new(2027, 1, 1)], "before the claim month is untouched"
    assert_equal 100_000_00, row.forecast[Date.new(2027, 2, 1)]
    assert_equal 40_000_00, row.forecast[Date.new(2027, 3, 1)], "claim month shows the claimed amount"
    assert_equal 120_000_00, row.forecast[Date.new(2027, 4, 1)], "the 60k balance is spread to next months with values"
    assert_equal 120_000_00, row.forecast[Date.new(2027, 5, 1)]
    assert_equal 120_000_00, row.forecast[Date.new(2027, 6, 1)]
    assert_equal 600_000_00, row.forecast.values.sum, "the trade total is preserved"
    assert_equal 300_000_00, peer.forecast.values.sum, "other trades are untouched"
    assert_equal 900_000_00, result.forecast_total_cents
    assert_equal({ Date.new(2027, 3, 1) => 40_000_00 }, result.uncertified_progress_claim_by_month)
    assert_equal 40_000_00, result.uncertified_progress_claim_total_cents
  end

  test "a claimed amount greater than the planned month takes the balance from next months with values" do
    claim.lines.create!(trade: @formwork, description: "Formwork", this_month_claim_cents: 250_000_00)

    result = forecast
    row = result.rows.find { |entry| entry.trade.id == @formwork.id }

    assert_equal 250_000_00, row.forecast[Date.new(2027, 3, 1)]
    assert_equal 50_000_00, row.forecast[Date.new(2027, 4, 1)]
    assert_equal 50_000_00, row.forecast[Date.new(2027, 5, 1)]
    assert_equal 50_000_00, row.forecast[Date.new(2027, 6, 1)]
    assert_equal 600_000_00, row.forecast.values.sum, "the trade total is preserved"
    assert_equal 900_000_00, result.forecast_total_cents
  end

  test "a certified progress claim no longer reduces the forecast" do
    certified = claim(certified: true)
    certified.lines.create!(trade: @formwork, description: "Formwork", this_month_claim_cents: 250_000_00)

    result = forecast

    assert_not result.progress_claims?
    assert_equal 900_000_00, result.forecast_total_cents
  end

  test "a claim covered by a confirmed certificate is ignored" do
    cert = @project.payment_certificates.create!(
      number: 12, date_issued: Date.new(2027, 4, 10), reference_date: Date.new(2027, 3, 31),
      payment_due_on: Date.new(2027, 4, 21), claimed_cents: 200_000_00, assessed_cents: 200_000_00,
      previously_certified_cents: 0, assessed_to_date_cents: 200_000_00, contract_works_cents: 900_000_00,
      variations_cents: 0, contract_total_cents: 900_000_00, confirmed_at: Time.current
    )
    claim.lines.create!(trade: @formwork, description: "Formwork", this_month_claim_cents: 250_000_00)

    result = forecast

    assert result.certificates?
    assert_empty result.uncertified_progress_claim_by_month
    assert_equal 900_000_00, result.forecast_total_cents

    certified = ProgressClaim.certify_covered_by!(project: @project, certificate: cert)
    assert_equal 1, certified.size
    assert @project.progress_claims.sole.certified?
    assert_equal cert, @project.progress_claims.sole.certified_by_certificate

    released = ProgressClaim.release_certificate!(cert)
    assert_equal 1, released.size
    assert_nil @project.progress_claims.sole.reload.certified_at
  end

  test "a claim displays the claimed amount in the current month even when that month has a certified actual" do
    certificate = @project.payment_certificates.create!(
      number: 11, date_issued: Date.new(2027, 3, 10), reference_date: Date.new(2027, 2, 28),
      payment_due_on: Date.new(2027, 3, 21), claimed_cents: 100_000_00, assessed_cents: 100_000_00,
      previously_certified_cents: 0, assessed_to_date_cents: 100_000_00, contract_works_cents: 900_000_00,
      variations_cents: 0, contract_total_cents: 900_000_00, confirmed_at: Time.current
    )
    claim.lines.create!(trade: @formwork, description: "Formwork", this_month_claim_cents: 50_000_00)

    result = forecast
    row = result.rows.find { |entry| entry.trade.id == @formwork.id }

    assert_equal 100_000_00, result.certified_actual_by_month[Date.new(2027, 3, 1)]
    assert_equal 50_000_00, result.uncertified_progress_claim_by_month[Date.new(2027, 3, 1)]
    assert_equal 50_000_00, result.uncertified_progress_claim_total_cents
    assert_equal 900_000_00, result.forecast_total_cents
    assert_equal 50_000_00, row.forecast[Date.new(2027, 3, 1)], "current month trade cell shows the claim"
    assert_equal 50_000_00, result.forecast_by_month[Date.new(2027, 3, 1)]
    assert certificate.confirmed?
  end

  test "activity rows still add up to the reduced trade forecast" do
    @formwork.trade_activities.create!(name: "Levels 1-2", amount_cents: 300_000_00,
                                       starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 3, 31),
                                       spread: "even")
    claim.lines.create!(trade: @formwork, description: "Formwork", this_month_claim_cents: 250_000_00)

    result = forecast
    row = result.rows.find { |entry| entry.trade.id == @formwork.id }
    components = row.activity_rows.map(&:forecast)
    components << row.remainder.forecast if row.remainder

    assert_equal row.forecast, month_totals(components).reject { |_month, cents| cents.zero? }
  end
end
