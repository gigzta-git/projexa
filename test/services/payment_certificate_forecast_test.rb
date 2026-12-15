# frozen_string_literal: true

require "test_helper"

# The forecast with payment certificates: certified cash is actual, the remaining
# contract value is spread after the payment date, and the total ties to the latest
# certificate's contract total.
class PaymentCertificateForecastTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Cert forecast #{SecureRandom.hex(3)}")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @periods = {}
    (Date.new(2027, 1, 1)..Date.new(2027, 6, 1)).step(1.month) do |date|
      @periods[date] = @project.project_periods.create!(starts_on: date)
    end
    # $600k over Jan–Jun 2027 for Formwork, $300k the same months for Concrete.
    @trade = monthly_trade("Formwork", 100_000_00)
    @peer = monthly_trade("Concrete", 50_000_00)
  end

  def monthly_trade(name, cents)
    trade = @structure.trades.create!(name: name, starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 6, 30))
    @periods.each_value do |period|
      trade.trade_costs.create!(basis: "monthly", project_period: period, amount_cents: cents)
    end
    trade
  end

  def certificate(attributes = {})
    @project.payment_certificates.create!({
      number: 11, date_issued: Date.new(2027, 3, 10), reference_date: Date.new(2027, 2, 28),
      payment_due_on: Date.new(2027, 3, 21), claimed_cents: 200_000_00, assessed_cents: 200_000_00,
      previously_certified_cents: 100_000_00, assessed_to_date_cents: 300_000_00,
      contract_works_cents: 950_000_00, variations_cents: 0, contract_total_cents: 950_000_00,
      confirmed_at: Time.current
    }.merge(attributes))
  end

  def forecast = CashFlowForecast.new(@project.reload).call

  test "without certificates the forecast is the baseline" do
    result = forecast

    assert_not result.certificates?
    assert_equal 900_000_00, result.forecast_total_cents
    assert_empty result.certified_actual_by_month
  end

  test "a draft certificate is not applied until it is confirmed" do
    draft = certificate(confirmed_at: nil)

    result = forecast
    assert_not result.certificates?
    assert_equal 900_000_00, result.forecast_total_cents

    draft.update!(confirmed_at: Time.current)
    result = forecast
    assert result.certificates?
    assert_equal 950_000_00, result.forecast_total_cents
    assert_equal 300_000_00, result.certified_total_cents
  end

  test "the forecast total ties to the certificate's contract total" do
    certificate

    result = forecast

    assert result.certificates?
    assert_equal 950_000_00, result.forecast_total_cents
    assert_equal 950_000_00, ProjectForecast.for(@project, result: result, side: :forecast).committed_cents
  end

  test "certified cash is actual, and the remainder is spread over the months after payment" do
    certificate

    result = forecast

    # Certified before this claim ($100k) sits the month before the earliest claim; the
    # $200k assessed this claim lands in the month it is payable (March).
    assert_equal 100_000_00, result.certified_actual_by_month[Date.new(2027, 1, 1)]
    assert_equal 200_000_00, result.certified_actual_by_month[Date.new(2027, 3, 1)]
    assert_equal 300_000_00, result.certified_total_cents

    # Everything before April is now the certified actual only.
    assert_equal 100_000_00, result.forecast_by_month[Date.new(2027, 1, 1)]
    assert_equal 0, result.forecast_by_month[Date.new(2027, 2, 1)]
    assert_equal 200_000_00, result.forecast_by_month[Date.new(2027, 3, 1)]

    # $650k remaining over Apr–Jun, on the forecast's own shape (equal months → even split).
    assert_equal 650_000_00, result.remaining_after_certificates_cents
    assert_equal 650_000_00, [ Date.new(2027, 4, 1), Date.new(2027, 5, 1), Date.new(2027, 6, 1) ].sum { |m| result.forecast_by_month[m] }
    assert_equal 216_666_67, result.forecast_by_month[Date.new(2027, 4, 1)]
    assert_equal 950_000_00, result.forecast_total_cents
  end

  test "the remaining value follows the delayed forecast shape" do
    @project.delays.create!(starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 3, 31),
                            days_lost: 20, scope: "project", method: "stretch")
    certificate(number: 11, assessed_cents: 100_000_00, assessed_to_date_cents: 100_000_00,
                previously_certified_cents: 0, contract_total_cents: 900_000_00)

    result = forecast
    delayed = CashFlowForecast.new(@project).call
    future = result.months.select { |month| month > Date.new(2027, 3, 1) }

    assert_equal 800_000_00, result.remaining_after_certificates_cents
    assert_equal 800_000_00, future.sum { |month| result.forecast_by_month[month] }
    # A month the delayed shape pushes money into (July, after the stretch) carries some.
    assert_operator result.forecast_by_month[Date.new(2027, 7, 1)].to_i, :>, 0
    assert_equal 900_000_00, result.forecast_total_cents
    assert_equal delayed.forecast_by_month[Date.new(2027, 7, 1)], delayed.forecast_by_month[Date.new(2027, 7, 1)]
  end

  test "an earlier certificate still contributes its assessed actual to its payable month" do
    certificate(number: 10, date_issued: Date.new(2027, 2, 10), reference_date: Date.new(2027, 1, 31),
                payment_due_on: Date.new(2027, 2, 21), claimed_cents: 100_000_00, assessed_cents: 100_000_00,
                previously_certified_cents: 100_000_00, assessed_to_date_cents: 200_000_00,
                contract_works_cents: 900_000_00, contract_total_cents: 900_000_00)
    certificate(number: 11, assessed_cents: 150_000_00, assessed_to_date_cents: 350_000_00,
                previously_certified_cents: 200_000_00, contract_total_cents: 900_000_00)

    result = forecast

    assert_equal 100_000_00, result.certified_actual_by_month[Date.new(2027, 2, 1)]
    assert_equal 150_000_00, result.certified_actual_by_month[Date.new(2027, 3, 1)]
    # $350k certified to date less the two itemised claims = $100k certified earlier.
    assert_equal 100_000_00, result.certified_actual_by_month[Date.new(2026, 12, 1)]
    assert_equal 350_000_00, result.certified_total_cents
    assert_equal 900_000_00, result.forecast_total_cents
  end

  test "removing the certificate puts the forecast back to the plan and delays" do
    cert = certificate
    assert_equal 950_000_00, forecast.forecast_total_cents

    cert.destroy

    result = forecast
    assert_not result.certificates?
    assert_equal 900_000_00, result.forecast_total_cents
    assert_equal result.baseline_total_cents, result.forecast_total_cents
  end
end
