# frozen_string_literal: true

require "test_helper"

# The payment certificate arithmetic: the certified money is actual, the remaining
# contract value is re-spread after the payment date, and the forecast total ties to
# the certificate — through multiple certificates, drafts, removed certificates,
# delays and re-dated trades.
class CalculationCertificatesTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Cert calc #{SecureRandom.hex(3)}",
                               currency: "AUD", working_days: [ 1, 2, 3, 4, 5 ])
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @periods = {}
    (Date.new(2027, 1, 1)..Date.new(2027, 6, 1)).step(1.month) do |date|
      @periods[date] = @project.project_periods.create!(starts_on: date)
    end
    @trade = monthly_trade("Formwork", 100_000_00) # 600k
    @peer = monthly_trade("Concrete", 50_000_00)   # 300k
  end

  def monthly_trade(name, cents, discipline: @structure)
    trade = discipline.trades.create!(name: name, starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 6, 30))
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

  # --- The shape of the adjusted forecast ------------------------------------

  test "the forecast total ties to the certificate's contract total, to the cent, and the result adds up" do
    cert = certificate(contract_total_cents: 950_000_01, contract_works_cents: 950_000_01)
    result = forecast

    assert result.certificates?
    assert_equal 950_000_01, result.forecast_total_cents
    assert_equal cert.assessed_to_date_cents, result.certified_total_cents
    assert_equal cert.contract_total_cents - cert.assessed_to_date_cents, result.remaining_after_certificates_cents
    assert_equal 900_000_00, result.baseline_total_cents
    assert_equal result.forecast_total_cents - result.baseline_total_cents, result.delta_total_cents
    assert_equal 50_000_01, result.delta_total_cents
    assert_equal result.forecast_total_cents, result.forecast_by_month.values.sum
    assert_equal result.baseline_total_cents, result.baseline_by_month.values.sum
    assert_equal result.months.sort, result.forecast_by_month.keys.sort
    assert_equal result.months.sort, result.baseline_by_month.keys.sort
    assert_equal result.months.sort, result.delta_by_month.keys.sort
  end

  test "certified cash is actual: the claim in its payment month, the opening before the earliest reference" do
    certificate
    result = forecast

    assert_equal({ Date.new(2027, 1, 1) => 100_000_00, Date.new(2027, 3, 1) => 200_000_00 },
                 result.certified_actual_by_month)
    # Everything up to the payment month is the certified actual only.
    assert_equal 100_000_00, result.forecast_by_month[Date.new(2027, 1, 1)]
    assert_equal 0, result.forecast_by_month[Date.new(2027, 2, 1)]
    assert_equal 200_000_00, result.forecast_by_month[Date.new(2027, 3, 1)]

    # The 650k remaining is spread over Apr-Jun on the forecast's shape (150k a month).
    remainder = 950_000_00 - 300_000_00
    expected = MoneySplitter.allocate(remainder, [ 150_000_00, 150_000_00, 150_000_00 ])
    [ Date.new(2027, 4, 1), Date.new(2027, 5, 1), Date.new(2027, 6, 1) ].each_with_index do |month, index|
      assert_equal expected[index], result.forecast_by_month[month], "month #{month.strftime('%b %Y')}"
    end
    assert_equal remainder, expected.sum
    assert_equal 950_000_00, result.forecast_total_cents
  end

  test "the remaining contract value is spread on the delayed forecast's own shape" do
    @project.delays.create!(kind: "weather", starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 5, scope: "project", method: "stretch")
    # Look at the delay-adjusted plan before any certificate.
    base = forecast
    assert_not base.certificates?

    certificate
    result = forecast

    cutoff = Date.new(2027, 3, 1)
    future_months = base.forecast_by_month.keys.select { |month| month > cutoff }.sort
    weights = future_months.map { |month| [ base.forecast_by_month[month], 0 ].max }
    remainder = 950_000_00 - 300_000_00
    expected = MoneySplitter.allocate(remainder, weights)

    assert_equal future_months.size, expected.size
    future_months.each_with_index do |month, index|
      assert_equal expected[index], result.forecast_by_month[month], "future month #{month.strftime('%b %Y')}"
    end
    assert_equal remainder, future_months.sum { |month| result.forecast_by_month[month] }
    assert_equal 950_000_00, result.forecast_total_cents
    assert_equal 900_000_00, result.baseline_total_cents, "the baseline is never touched by a certificate"
  end

  test "every certificate contributes its assessed money in its own payment month; the gap is an opening actual" do
    # #11 recorded first, #10 second: the latest is picked by payment date, not by id.
    certificate(number: 11, date_issued: Date.new(2027, 3, 10), reference_date: Date.new(2027, 2, 28),
                payment_due_on: Date.new(2027, 3, 21), claimed_cents: 150_000_00, assessed_cents: 150_000_00,
                previously_certified_cents: 200_000_00, assessed_to_date_cents: 350_000_00,
                contract_total_cents: 950_000_00)
    certificate(number: 10, date_issued: Date.new(2027, 2, 10), reference_date: Date.new(2027, 1, 31),
                payment_due_on: Date.new(2027, 2, 21), claimed_cents: 100_000_00, assessed_cents: 100_000_00,
                previously_certified_cents: 100_000_00, assessed_to_date_cents: 200_000_00,
                contract_total_cents: 900_000_00)

    result = forecast

    assert_equal 950_000_00, result.forecast_total_cents, "the latest certificate (#11) sets the total"
    assert_equal({ Date.new(2026, 12, 1) => 100_000_00, Date.new(2027, 2, 1) => 100_000_00,
                   Date.new(2027, 3, 1) => 150_000_00 }, result.certified_actual_by_month)
    assert_equal 350_000_00, result.certified_total_cents
    # Opening: 350k certified to date less the two itemised claims (100k + 150k) = 100k
    # certified before the earliest certificate, in the month before its reference date.
    assert_equal 100_000_00, result.certified_actual_by_month[Date.new(2026, 12, 1)]
  end

  test "a gap in the certificate numbers is filled by the opening actual, so the actuals match certified-to-date" do
    certificate(number: 11, date_issued: Date.new(2027, 3, 10), reference_date: Date.new(2027, 2, 28),
                payment_due_on: Date.new(2027, 3, 21), claimed_cents: 50_000_00, assessed_cents: 50_000_00,
                previously_certified_cents: 50_000_00, assessed_to_date_cents: 100_000_00,
                contract_total_cents: 900_000_00)
    certificate(number: 13, date_issued: Date.new(2027, 5, 10), reference_date: Date.new(2027, 4, 30),
                payment_due_on: Date.new(2027, 5, 21), claimed_cents: 70_000_00, assessed_cents: 70_000_00,
                previously_certified_cents: 230_000_00, assessed_to_date_cents: 300_000_00,
                contract_total_cents: 900_000_00)

    result = forecast

    actuals = result.certified_actual_by_month
    assert_equal 300_000_00, actuals.values.sum, "actuals equal certified-to-date"
    assert_equal 180_000_00, actuals[Date.new(2027, 1, 1)], "opening before the earliest reference month (Feb - 1)"
    assert_equal 50_000_00, actuals[Date.new(2027, 3, 1)]
    assert_equal 70_000_00, actuals[Date.new(2027, 5, 1)]
    assert_equal 900_000_00, result.forecast_total_cents
  end

  test "two certificates payable in the same month add their assessed amounts in that month" do
    certificate(number: 11, date_issued: Date.new(2027, 3, 10), reference_date: Date.new(2027, 2, 28),
                payment_due_on: Date.new(2027, 3, 21), claimed_cents: 120_000_00, assessed_cents: 120_000_00,
                previously_certified_cents: 100_000_00, assessed_to_date_cents: 220_000_00,
                contract_total_cents: 900_000_00)
    certificate(number: 12, date_issued: Date.new(2027, 3, 12), reference_date: Date.new(2027, 2, 28),
                payment_due_on: Date.new(2027, 3, 21), claimed_cents: 80_000_00, assessed_cents: 80_000_00,
                previously_certified_cents: 220_000_00, assessed_to_date_cents: 300_000_00,
                contract_total_cents: 950_000_00)

    result = forecast

    assert_equal 200_000_00, result.certified_actual_by_month[Date.new(2027, 3, 1)], "120k + 80k in the same month"
    assert_equal 100_000_00, result.certified_actual_by_month[Date.new(2027, 1, 1)], "opening = 300k - 200k"
    assert_equal 300_000_00, result.certified_total_cents
    assert_equal 950_000_00, result.forecast_total_cents
  end

  # --- Drafts, confirmation and removal --------------------------------------

  test "a draft certificate is ignored until confirmed, and removing the latest falls back" do
    older = certificate(number: 10, date_issued: Date.new(2027, 2, 10), reference_date: Date.new(2027, 1, 31),
                        payment_due_on: Date.new(2027, 2, 21), claimed_cents: 100_000_00, assessed_cents: 100_000_00,
                        previously_certified_cents: 100_000_00, assessed_to_date_cents: 200_000_00,
                        contract_total_cents: 900_000_00)
    draft = certificate(number: 11, confirmed_at: nil, contract_total_cents: 1_000_000_00)

    result = forecast
    assert_equal 900_000_00, result.forecast_total_cents, "the draft is not applied"
    assert_equal({ Date.new(2026, 12, 1) => 100_000_00, Date.new(2027, 2, 1) => 100_000_00 },
                 result.certified_actual_by_month)

    draft.update!(confirmed_at: Time.current)
    result = forecast
    assert_equal 1_000_000_00, result.forecast_total_cents
    assert_equal({ Date.new(2027, 2, 1) => 100_000_00, Date.new(2027, 3, 1) => 200_000_00 },
                 result.certified_actual_by_month, "100k + 200k itemised = the 300k certified to date")
    assert_equal draft.assessed_to_date_cents, result.certified_total_cents

    draft.destroy
    result = forecast
    assert_equal 900_000_00, result.forecast_total_cents, "back to the previous certificate"
    assert_equal({ Date.new(2026, 12, 1) => 100_000_00, Date.new(2027, 2, 1) => 100_000_00 },
                 result.certified_actual_by_month)

    older.destroy
    result = forecast
    assert_not result.certificates?
    assert_equal 900_000_00, result.baseline_total_cents
    assert_equal result.baseline_total_cents, result.forecast_total_cents
  end

  # --- Edge cases --------------------------------------------------------------

  test "a certificate dated after the last forecast month still ties to its contract total" do
    small = Project.create!(organization: organizations(:acme), name: "Tail test #{SecureRandom.hex(3)}")
    structure = small.trade_disciplines.find_by!(code: "structure")
    periods = (Date.new(2027, 1, 1)..Date.new(2027, 3, 1)).step(1.month).map { |d| small.project_periods.create!(starts_on: d) }
    trade = structure.trades.create!(name: "Work", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 3, 31))
    periods.each { |period| trade.trade_costs.create!(basis: "monthly", project_period: period, amount_cents: 100_000_00) }
    small.payment_certificates.create!(
      number: 1, date_issued: Date.new(2027, 6, 5), reference_date: Date.new(2027, 5, 31),
      payment_due_on: Date.new(2027, 6, 21), claimed_cents: 300_000_00, assessed_cents: 300_000_00,
      previously_certified_cents: 0, assessed_to_date_cents: 300_000_00,
      contract_works_cents: 300_000_00, contract_total_cents: 300_000_00, confirmed_at: Time.current
    )

    result = CashFlowForecast.new(small.reload).call
    assert_equal 300_000_00, result.forecast_total_cents
    assert_equal({ Date.new(2027, 6, 1) => 300_000_00 }, result.certified_actual_by_month)
    assert_equal 0, result.remaining_after_certificates_cents, "fully certified: nothing is forecast"

    # Over-certified by 50k: the remainder is zero, the actuals stand.
    small.payment_certificates.update_all(assessed_to_date_cents: 350_000_00)
    result = CashFlowForecast.new(small.reload).call
    assert_equal 350_000_00, result.forecast_total_cents
    assert_equal 0, result.remaining_after_certificates_cents
  end

  test "a certificate whose remainder has no future month to land in goes into the next month" do
    small = Project.create!(organization: organizations(:acme), name: "Fallback test #{SecureRandom.hex(3)}")
    structure = small.trade_disciplines.find_by!(code: "structure")
    periods = (Date.new(2027, 1, 1)..Date.new(2027, 3, 1)).step(1.month).map { |d| small.project_periods.create!(starts_on: d) }
    trade = structure.trades.create!(name: "Work", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 3, 31))
    periods.each { |period| trade.trade_costs.create!(basis: "monthly", project_period: period, amount_cents: 100_000_00) }
    small.payment_certificates.create!(
      number: 1, date_issued: Date.new(2027, 6, 5), reference_date: Date.new(2027, 5, 31),
      payment_due_on: Date.new(2027, 6, 21), claimed_cents: 300_000_00, assessed_cents: 300_000_00,
      previously_certified_cents: 0, assessed_to_date_cents: 300_000_00,
      contract_works_cents: 350_000_00, contract_total_cents: 350_000_00, confirmed_at: Time.current
    )

    result = CashFlowForecast.new(small.reload).call
    assert_equal 350_000_00, result.forecast_total_cents
    assert_equal 50_000_00, result.forecast_by_month[Date.new(2027, 7, 1)], "the 50k remainder lands in July"
    assert_equal 300_000_00, result.forecast_by_month[Date.new(2027, 6, 1)]
  end

  test "a certificate on a project with no trades is entirely actual and forecast" do
    empty = Project.create!(organization: organizations(:acme), name: "No trades #{SecureRandom.hex(3)}")
    certificate = empty.payment_certificates.create!(
      number: 1, date_issued: Date.new(2027, 2, 1), reference_date: Date.new(2027, 1, 31),
      payment_due_on: Date.new(2027, 2, 21), claimed_cents: 100_000_00, assessed_cents: 100_000_00,
      previously_certified_cents: 0, assessed_to_date_cents: 100_000_00,
      contract_works_cents: 100_000_00, contract_total_cents: 100_000_00, confirmed_at: Time.current
    )

    result = CashFlowForecast.new(empty.reload).call
    assert_equal certificate.contract_total_cents, result.forecast_total_cents
    assert_equal({ Date.new(2027, 2, 1) => 100_000_00 }, result.certified_actual_by_month)
    assert_equal 100_000_00, result.forecast_by_month[Date.new(2027, 2, 1)]
  end

  test "a fully certified contract has no remainder and the forecast is all actuals" do
    certificate(claimed_cents: 200_000_00, assessed_cents: 200_000_00, previously_certified_cents: 700_000_00,
                assessed_to_date_cents: 900_000_00, contract_works_cents: 900_000_00, contract_total_cents: 900_000_00)

    result = forecast

    assert_equal 900_000_00, result.forecast_total_cents
    assert_equal 0, result.remaining_after_certificates_cents
    assert_equal({ Date.new(2027, 1, 1) => 700_000_00, Date.new(2027, 3, 1) => 200_000_00 },
                 result.certified_actual_by_month)
    assert_equal 900_000_00, result.forecast_by_month.values.sum
    assert_equal 900_000_00, result.certified_total_cents
  end

  # --- Changing dates and certificates ---------------------------------------

  test "updating a certificate's payment date moves the actual month and the re-spread cutoff" do
    cert = certificate
    result = forecast
    assert_equal 200_000_00, result.forecast_by_month[Date.new(2027, 3, 1)]
    assert_operator result.forecast_by_month[Date.new(2027, 4, 1)], :>, 0

    cert.update!(payment_due_on: Date.new(2027, 5, 21))

    result = forecast
    assert_nil result.certified_actual_by_month[Date.new(2027, 3, 1)]
    assert_equal 200_000_00, result.certified_actual_by_month[Date.new(2027, 5, 1)]
    # Cutoff moved to May: April's forecast is zeroed and the 650k remainder lands in June.
    assert_equal 0, result.forecast_by_month[Date.new(2027, 4, 1)]
    assert_equal 650_000_00, result.forecast_by_month[Date.new(2027, 6, 1)]
    assert_equal 950_000_00, result.forecast_total_cents
  end

  test "updating a certificate's reference date moves the opening actual month" do
    cert = certificate
    assert_equal 100_000_00, forecast.certified_actual_by_month[Date.new(2027, 1, 1)]

    cert.update!(reference_date: Date.new(2027, 1, 31))

    actuals = forecast.certified_actual_by_month
    assert_equal 100_000_00, actuals[Date.new(2026, 12, 1)]
    assert_nil actuals[Date.new(2027, 1, 1)]
    assert_equal 200_000_00, actuals[Date.new(2027, 3, 1)]
  end

  test "re-dating and re-spreading the trades changes the certificate's future distribution, not its total" do
    certificate
    before = forecast
    assert_equal 950_000_00, before.forecast_total_cents

    # Move Formwork's money to Apr-Jun only, keeping the same 600k.
    @trade.update!(starts_on: Date.new(2027, 4, 1), finishes_on: Date.new(2027, 6, 30))
    @trade.set_cost!(amount_cents: 600_000_00, spread: "even")

    result = forecast
    weights = [ 250_000_00, 250_000_00, 250_000_00 ]
    expected = MoneySplitter.allocate(650_000_00, weights)
    [ Date.new(2027, 4, 1), Date.new(2027, 5, 1), Date.new(2027, 6, 1) ].each_with_index do |month, index|
      assert_equal expected[index], result.forecast_by_month[month], "month #{month.strftime('%b %Y')}"
    end
    assert_equal 950_000_00, result.forecast_total_cents, "the certificate total does not move with the plan"
    assert_equal before.certified_actual_by_month, result.certified_actual_by_month, "actuals are facts, not plan"
  end

  test "a delay and a certificate together: the delay shapes the future, the certificate anchors the past" do
    @project.delays.create!(kind: "weather", starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 10, scope: "project", method: "stretch")
    certificate

    result = forecast
    assert_equal 950_000_00, result.forecast_total_cents
    assert_equal 900_000_00, result.baseline_total_cents, "the delay never changes the baseline"
    assert_equal 100_000_00, result.certified_total_cents - 200_000_00
    assert_equal 650_000_00, [ Date.new(2027, 4, 1), Date.new(2027, 5, 1), Date.new(2027, 6, 1) ].sum { |month| result.forecast_by_month[month].to_i }
    assert_equal 200_000_00, result.forecast_by_month[Date.new(2027, 3, 1)]

    # Removing the delay returns the same 950k total, distributed over Apr-Jun.
    @project.delays.destroy_all
    plain = forecast
    assert_equal 950_000_00, plain.forecast_total_cents
    assert_equal 650_000_00, [ Date.new(2027, 4, 1), Date.new(2027, 5, 1), Date.new(2027, 6, 1) ].sum { |month| plain.forecast_by_month[month].to_i }
  end

  test "a shift delay shapes the future months the certificate's remainder spreads over" do
    @project.delays.create!(kind: "weather", starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 20, scope: "project", method: "shift")
    base = forecast
    assert_not base.certificates?
    assert_equal 0, base.forecast_by_month[Date.new(2027, 1, 1)].to_i, "the shift empties January"
    assert_operator base.forecast_by_month[Date.new(2027, 2, 1)].to_i, :>, 0, "and the first month of money is February"

    certificate
    result = forecast

    cutoff = Date.new(2027, 3, 1)
    future_months = base.forecast_by_month.keys.select { |month| month > cutoff }.sort
    weights = future_months.map { |month| [ base.forecast_by_month[month], 0 ].max }
    expected = MoneySplitter.allocate(650_000_00, weights)
    future_months.each_with_index do |month, index|
      assert_equal expected[index], result.forecast_by_month[month], "shifted future month #{month.strftime('%b %Y')}"
    end
    assert_equal 650_000_00, future_months.sum { |month| result.forecast_by_month[month] }
    assert_equal 950_000_00, result.forecast_total_cents
    assert_equal 100_000_00, result.forecast_by_month[Date.new(2027, 1, 1)], "opening actual"
    assert_equal 200_000_00, result.forecast_by_month[Date.new(2027, 3, 1)], "claim actual"
  end

  # --- Projected total at completion -----------------------------------------

  test "the stance allowance is applied to the certificate-shaped forecast total" do
    certificate

    balanced = ProjectForecast.for(@project.reload, result: forecast, side: :forecast)
    assert_equal 950_000_00, balanced.committed_cents
    assert_equal 0, balanced.provisional_cents
    assert_equal (950_000_00 * 2.5 / 100).round, balanced.contingency_cents
    assert_equal 950_000_00 + balanced.contingency_cents, balanced.projected_cents

    ensure_cash_flow(@project).update!(forecast_stance: "aggressive", contingency_pct: 0,
                                         include_provisional_sums: false)
    aggressive = ProjectForecast.for(@project.reload, result: forecast, side: :forecast)
    assert_equal 950_000_00, aggressive.committed_cents
    assert_equal 0, aggressive.contingency_cents
    assert_equal 950_000_00, aggressive.projected_cents

    baseline_side = ProjectForecast.for(@project.reload, result: forecast, side: :baseline)
    assert_equal 900_000_00, baseline_side.committed_cents, "the baseline side ignores certificates"
  end

  # --- Model, importer and report --------------------------------------------

  test "a certificate validates its identity, dates and amount shapes" do
    cert = certificate
    duplicate = @project.payment_certificates.new(
      number: cert.number, date_issued: cert.date_issued, reference_date: cert.reference_date,
      payment_due_on: cert.payment_due_on, contract_total_cents: 1, assessed_to_date_cents: 0
    )
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:number], "has already been taken"

    other_project = Project.create!(organization: organizations(:globex), name: "Other")
    same_number = other_project.payment_certificates.create!(
      number: cert.number, date_issued: cert.date_issued, reference_date: cert.reference_date,
      payment_due_on: cert.payment_due_on, contract_total_cents: 1, assessed_to_date_cents: 0, confirmed_at: Time.current
    )
    assert same_number.valid?, "the number is only unique within a project"

    missing_dates = @project.payment_certificates.new(number: 99)
    assert_not missing_dates.valid?
    assert missing_dates.errors[:date_issued].present?
    assert missing_dates.errors[:payment_due_on].present?

    assert_equal "Payment Schedule No. #{cert.number}", cert.label
    assert_equal cert.label, cert.audit_label
    assert_equal 650_000_00, cert.remaining_cents
  end

  test "certificate amounts derive difference and remaining without storing them twice" do
    cert = certificate(claimed_cents: 101_335_158, assessed_cents: 95_716_046,
                       assessed_to_date_cents: 1_112_299_825, contract_total_cents: 7_293_516_539)

    assert_equal(-5_619_112, cert.difference_cents)
    assert_equal 6_181_216_714, cert.remaining_cents
  end

  test "latest first orders confirmed certificates by payment date, then reference, then number" do
    a = certificate(number: 1, payment_due_on: Date.new(2027, 2, 21), reference_date: Date.new(2027, 1, 31))
    b = certificate(number: 2, payment_due_on: Date.new(2027, 3, 21), reference_date: Date.new(2027, 2, 28))
    c = certificate(number: 3, payment_due_on: Date.new(2027, 3, 21), reference_date: Date.new(2027, 2, 28))
    draft = certificate(number: 4, payment_due_on: Date.new(2027, 4, 21), reference_date: Date.new(2027, 3, 31),
                        confirmed_at: nil)

    assert_equal [ draft.id, c.id, b.id, a.id ], @project.payment_certificates.latest_first.pluck(:id)
    assert_equal [ c.id, b.id, a.id ], @project.payment_certificates.confirmed.latest_first.pluck(:id)
  end

  test "the importer stores a draft with its report, maps lines and refuses the same schedule twice" do
    text = File.read(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"))
    structure = @project.trade_disciplines.find_by!(code: "structure")
    precast = structure.trades.create!(name: "Precast", starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 3, 31))
    scaffold = structure.trades.create!(name: "Scaffold", starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 3, 31))
    concrete = structure.trades.create!(name: "Concrete Works", starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 3, 31))

    cert = PaymentCertificateImporter.new(project: @project.reload).import(PaymentCertificateImporter.parse(text))

    assert cert.draft?
    assert_equal 51, cert.lines.count
    assert_equal 7_293_516_539, cert.lines.sum(:contract_value_cents)
    assert_equal 1_112_299_825, cert.lines.sum(:assessed_to_date_cents)
    assert_equal 95_716_046, cert.lines.sum(:this_month_assessed_cents)
    assert_equal(-5_619_112, cert.lines.sum(:difference_cents), "the line differences add to assessed less claimed")
    assert_equal 95_716_046 - 101_335_158, cert.lines.sum(:difference_cents)
    assert_equal precast.id, cert.lines.find_by!(code: "3.5").trade_id
    assert_equal scaffold.id, cert.lines.find_by!(code: "3.6").trade_id
    assert_equal concrete.id, cert.lines.find_by!(code: "3.1").trade_id
    assert_nil cert.lines.find_by!(code: "C").trade_id

    report = cert.report
    assert_equal 7_293_516_539, report["totals"]["contract_total_cents"]
    assert_equal 101_335_158, report["totals"]["claimed_cents"]
    assert_equal(-5_619_112, report["totals"]["assessment_adjustment_cents"])
    assert_equal 6_181_216_714, report["totals"]["remaining_cents"]
    touched = report["trades"].index_by { |row| row["trade_name"] }
    assert_equal [ "Precast", "Scaffold" ], touched.keys.sort
    assert_equal(-3_462_750, touched["Precast"]["difference_cents"])
    assert_equal 2_499_450, touched["Scaffold"]["this_month_assessed_cents"]
    assert_nil touched[concrete.name], "no movement this claim — unchanged"
    unmapped = report["unmapped_lines"].index_by { |row| row["description"] }
    assert_equal 10_263_306, unmapped["VARIATIONS"]["this_month_assessed_cents"]

    error = assert_raises(PaymentCertificateImporter::Error) do
      PaymentCertificateImporter.new(project: @project.reload).import(PaymentCertificateImporter.parse(text))
    end
    assert_match(/already on this project/, error.message)
  end

  test "the certificate report falls back to building itself when the stored snapshot is empty" do
    certificate
    cert = @project.payment_certificates.sole
    cert.update_columns(report: {})

    report = cert.report_data

    assert report["generated_at"].present?
    assert report.key?("trades")
    assert report.key?("totals")
    assert_equal cert.contract_total_cents, report["totals"]["contract_total_cents"]
  end
end
