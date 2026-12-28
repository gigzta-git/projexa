# frozen_string_literal: true

require "test_helper"

# Additions and variations in the forecast: the amount spreads evenly over the
# window's months on the forecast only, deductions keep their sign, Extend PC Date
# moves the project end and Hold PC Date leaves it, and variations sit on top of a
# confirmed certificate's forecast.
class ProjectVariationForecastTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Variation forecast #{SecureRandom.hex(3)}")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 4, 30))
    @trade.set_cost!(amount_cents: 600_000_00) # $150k in each of Jan-Apr 2027
  end

  def add_variation(attributes = {})
    @project.project_variations.create!({
      description: "Extra facade glazing", amount_cents: 85_000_00,
      starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 5, 31), effect: "hold_pc"
    }.merge(attributes))
  end

  def forecast = CashFlowForecast.new(@project.reload).call

  test "a variation spreads evenly over its window months into the forecast only" do
    add_variation
    result = forecast

    assert result.variations?
    assert_equal 85_000_00, result.variation_total_cents
    assert_equal({ Date.new(2027, 3, 1) => 28_333_34, Date.new(2027, 4, 1) => 28_333_33,
                   Date.new(2027, 5, 1) => 28_333_33 }, result.variation_by_month)

    assert_equal 600_000_00, result.baseline_total_cents, "the baseline stays the imported plan"
    assert_equal 685_000_00, result.forecast_total_cents
    assert_equal 85_000_00, result.delta_total_cents
    assert_equal 0, result.baseline_by_month[Date.new(2027, 5, 1)].to_i, "no baseline in May"
    assert_equal 2_833_333, result.forecast_by_month[Date.new(2027, 5, 1)].to_i
    assert_equal 15_000_000 + 2_833_334, result.forecast_by_month[Date.new(2027, 3, 1)].to_i
    assert_equal Date.new(2027, 5, 1), result.months.max, "a variation month after the trades is included"
  end

  test "a negative variation deducts evenly and lowers the forecast total" do
    add_variation(description: "Omitted joinery", amount_cents: -12_000_00,
                  starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 4, 30))
    result = forecast

    assert_equal(-12_000_00, result.variation_total_cents)
    assert_equal({ Date.new(2027, 3, 1) => -6_000_00, Date.new(2027, 4, 1) => -6_000_00 }, result.variation_by_month)
    assert_equal 588_000_00, result.forecast_total_cents
    assert_equal 600_000_00, result.baseline_total_cents
  end

  test "Extend PC Date moves the project end date out; Hold PC Date leaves it" do
    assert_equal Date.new(2027, 4, 30), @project.reload.finishes_on

    add_variation(effect: "hold_pc", finishes_on: Date.new(2027, 8, 31))
    assert_equal Date.new(2027, 4, 30), @project.reload.finishes_on, "Hold PC Date keeps the end date"

    add_variation(description: "Extended glazing", effect: "extend_pc", finishes_on: Date.new(2027, 8, 31))
    assert_equal Date.new(2027, 8, 31), @project.reload.finishes_on, "Extend PC Date moves the end out"

    # An Extend PC Date variation finishing earlier than today's end cannot shorten it.
    add_variation(description: "Short extension", effect: "extend_pc",
                  starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 6, 30))
    assert_equal Date.new(2027, 8, 31), @project.reload.finishes_on
  end

  test "a variation adds on top of a confirmed payment certificate's forecast" do
    @project.payment_certificates.create!(
      number: 11, date_issued: Date.new(2027, 3, 10), reference_date: Date.new(2027, 2, 28),
      payment_due_on: Date.new(2027, 3, 21), claimed_cents: 200_000_00, assessed_cents: 200_000_00,
      previously_certified_cents: 100_000_00, assessed_to_date_cents: 300_000_00,
      contract_works_cents: 950_000_00, variations_cents: 0, contract_total_cents: 950_000_00,
      confirmed_at: Time.current
    )
    assert_equal 950_000_00, forecast.forecast_total_cents

    add_variation(amount_cents: 30_000_00, starts_on: Date.new(2027, 4, 1), finishes_on: Date.new(2027, 4, 30))
    result = forecast

    assert_equal 980_000_00, result.forecast_total_cents, "the variation sits on top of the certificate"
    assert_equal 30_000_00, result.variation_by_month[Date.new(2027, 4, 1)]
  end

  test "the projected total at completion includes variations" do
    add_variation(amount_cents: 100_000_00)
    result = forecast
    projected = ProjectForecast.for(@project.reload, result: result, side: :forecast)

    assert_equal 700_000_00, projected.committed_cents
    assert_equal 17_500_00, projected.contingency_cents
    assert_equal 717_500_00, projected.projected_cents
  end
  test "multiple variations in the same months round to the cent and add up" do
    add_variation(description: "A", amount_cents: 10_001, starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 5, 31))
    add_variation(description: "B", amount_cents: 20_003, starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 5, 31))
    result = forecast

    assert_equal 30_004, result.variation_total_cents
    assert_equal 30_004, result.variation_by_month.values.sum
    expected_a = MoneySplitter.allocate(10_001, [ 1.0, 1.0, 1.0 ])
    expected_b = MoneySplitter.allocate(20_003, [ 1.0, 1.0, 1.0 ])
    expected = [ 0, 1, 2 ].to_h { |i| [ Date.new(2027, 3 + i, 1), expected_a[i] + expected_b[i] ] }
    assert_equal expected, result.variation_by_month
    assert_equal 600_000_00 + 30_004, result.forecast_total_cents
    assert_equal result.forecast_total_cents, result.forecast_by_month.values.sum
  end

  test "a single-day variation window lands wholly in that month" do
    add_variation(description: "One day extra", amount_cents: 12_345_00,
                  starts_on: Date.new(2027, 6, 15), finishes_on: Date.new(2027, 6, 15))
    result = forecast

    assert_equal({ Date.new(2027, 6, 1) => 12_345_00 }, result.variation_by_month)
    assert_equal Date.new(2027, 6, 1), result.months.max
    assert_equal 612_345_00, result.forecast_total_cents
    assert_equal 600_000_00, result.baseline_total_cents
  end

  test "a variation window crossing the year boundary spreads over every month" do
    add_variation(description: "Year end works", amount_cents: 100_000_00,
                  starts_on: Date.new(2027, 11, 10), finishes_on: Date.new(2028, 2, 5))
    result = forecast

    assert_equal [ Date.new(2027, 11, 1), Date.new(2027, 12, 1), Date.new(2028, 1, 1), Date.new(2028, 2, 1) ],
                 result.variation_by_month.keys
    assert_equal [ 25_000_00 ] * 4, result.variation_by_month.values
    assert_equal 700_000_00, result.forecast_total_cents
    assert_equal Date.new(2028, 2, 1), result.months.max
  end

  test "a large credit can make a month and the forecast total negative" do
    add_variation(description: "Major omission", amount_cents: -700_000_00,
                  starts_on: Date.new(2027, 5, 1), finishes_on: Date.new(2027, 5, 31))
    result = forecast

    assert_equal({ Date.new(2027, 5, 1) => -700_000_00 }, result.variation_by_month)
    assert_equal(-700_000_00, result.forecast_by_month[Date.new(2027, 5, 1)])
    assert_equal(-100_000_00, result.forecast_total_cents)
    assert_equal result.forecast_total_cents, result.forecast_by_month.values.sum
    assert_equal 600_000_00, result.baseline_total_cents
  end
  test "activity-based additions and credits combine with plain variations on the forecast only" do
    add_variation(description: "Plain addition", amount_cents: 85_000_00,
                  starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 5, 31))
    credit = add_variation(description: "Activity credit", amount_cents: -100_000_00,
                           starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 4, 30))
    credit.variation_activities.create!(name: "Omit marble", amount_cents: 60_000_00,
                                        starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 4, 30),
                                        spread: "even")
    credit.variation_activities.create!(name: "Omit joinery", amount_cents: 40_000_00,
                                        starts_on: Date.new(2027, 4, 1), finishes_on: Date.new(2027, 4, 30),
                                        spread: "even")
    credit.variation_activities.create!(name: "Added doors", amount_cents: 60_000_00,
                                        starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 4, 30),
                                        spread: "even")

    result = forecast

    # The credit's activities total 160k and are all negated; combined with the
    # plain +85k addition, variations net to -75k.
    assert_equal(-75_000_00, result.variation_total_cents)
    expected_mar = 28_333_34 - 60_000_00
    expected_apr = 28_333_33 - 100_000_00
    expected_may = 28_333_33
    assert_equal({ Date.new(2027, 3, 1) => expected_mar, Date.new(2027, 4, 1) => expected_apr,
                   Date.new(2027, 5, 1) => expected_may }, result.variation_by_month)
    assert_equal 600_000_00, result.baseline_total_cents
    assert_equal 525_000_00, result.forecast_total_cents
    assert_equal result.forecast_total_cents, result.forecast_by_month.values.sum
  end

  test "an activity-based Extend PC variation moves the project finish to its latest activity" do
    variation = add_variation(description: "Extended works", effect: "extend_pc",
                              amount_cents: 40_000_00, starts_on: Date.new(2027, 2, 1),
                              finishes_on: Date.new(2027, 2, 28))
    variation.variation_activities.create!(name: "Phase 1", amount_cents: 25_000_00,
                                           starts_on: Date.new(2027, 5, 1), finishes_on: Date.new(2027, 6, 30),
                                           spread: "even")
    assert_equal Date.new(2027, 6, 30), @project.reload.finishes_on

    phase2 = variation.variation_activities.create!(name: "Phase 2", amount_cents: 15_000_00,
                                                    starts_on: Date.new(2027, 7, 1), finishes_on: Date.new(2027, 8, 31),
                                                    spread: "even")
    assert_equal Date.new(2027, 8, 31), @project.reload.finishes_on

    phase2.destroy!
    assert_equal Date.new(2027, 6, 30), @project.reload.finishes_on
    assert_equal 25_000_00, variation.reload.amount_cents
  end
end
