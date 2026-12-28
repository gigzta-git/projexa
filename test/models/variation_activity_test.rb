# frozen_string_literal: true

require "test_helper"

# A variation's costed, dated activities: the variation's amount is their sign-kept
# total and its window spans their dates; with none it is a plain amount again.
class VariationActivityTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Variation activity #{SecureRandom.hex(3)}")
    @variation = add_variation
  end

  def add_variation(attributes = {})
    @project.project_variations.create!({
      description: "Extra facade glazing", amount_cents: 85_000_00,
      starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 5, 31), effect: "hold_pc"
    }.merge(attributes))
  end

  def add_activity(variation, name, amount, starts_on, finishes_on, spread: "even", occurs_on: nil)
    variation.variation_activities.create!(name: name, amount_cents: amount, starts_on: starts_on,
                                           finishes_on: finishes_on, spread: spread, occurs_on: occurs_on)
  end

  test "the variation's amount is the total of its activities and its window their span" do
    add_activity(@variation, "Glazing", 40_000_00, Date.new(2027, 3, 1), Date.new(2027, 4, 30))

    @variation.reload
    assert_equal 40_000_00, @variation.amount_cents
    assert_equal Date.new(2027, 3, 1), @variation.starts_on
    assert_equal Date.new(2027, 4, 30), @variation.finishes_on

    add_activity(@variation, "Doors", 20_000_00, Date.new(2027, 4, 15), Date.new(2027, 6, 30))

    @variation.reload
    assert_equal 60_000_00, @variation.amount_cents
    assert_equal Date.new(2027, 3, 1), @variation.starts_on
    assert_equal Date.new(2027, 6, 30), @variation.finishes_on
  end

  test "a negative variation deducts its activities and keeps its sign" do
    credit = add_variation(description: "Omitted joinery", amount_cents: -100_000_00,
                           starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 4, 30))

    add_activity(credit, "Joinery omitted", 60_000_00, Date.new(2027, 3, 1), Date.new(2027, 4, 30))
    assert_equal(-60_000_00, credit.reload.amount_cents)

    series = credit.month_series(@project.calendar)
    assert_equal({ Date.new(2027, 3, 1) => -30_000_00, Date.new(2027, 4, 1) => -30_000_00 }, series)

    activity = credit.variation_activities.sole
    activity.update!(amount_cents: 80_000_00)
    assert_equal(-80_000_00, credit.reload.amount_cents)
  end

  test "each activity's shape places its money in its own months" do
    add_activity(@variation, "Even", 100_000_00, Date.new(2027, 3, 1), Date.new(2027, 4, 30))
    add_activity(@variation, "On a date", 60_000_00, Date.new(2027, 5, 1), Date.new(2027, 5, 31),
                 spread: "on_date", occurs_on: Date.new(2027, 5, 15))

    series = @variation.reload.month_series(@project.calendar)
    assert_equal({ Date.new(2027, 3, 1) => 50_000_00, Date.new(2027, 4, 1) => 50_000_00,
                   Date.new(2027, 5, 1) => 60_000_00 }, series)
    assert_equal 160_000_00, series.values.sum
  end

  test "an s-curve activity splits its cost to the cent across its months" do
    add_activity(@variation, "Curved", 100_000_01, Date.new(2027, 3, 1), Date.new(2027, 8, 31),
                 spread: "s_curve")

    series = @variation.reload.month_series(@project.calendar)
    assert_equal 6, series.size
    assert_equal 100_000_01, series.values.sum
    assert_operator series[Date.new(2027, 5, 1)], :>, series[Date.new(2027, 3, 1)]
  end

  test "removing the last activity keeps the variation as a plain amount over its window" do
    activity = add_activity(@variation, "Glazing", 40_000_00, Date.new(2027, 3, 1), Date.new(2027, 4, 30))
    assert_equal 40_000_00, @variation.reload.amount_cents

    activity.destroy!

    variation = @variation.reload
    assert_equal 40_000_00, variation.amount_cents
    assert_equal Date.new(2027, 3, 1), variation.starts_on
    assert_equal Date.new(2027, 4, 30), variation.finishes_on
    assert_equal({ Date.new(2027, 3, 1) => 20_000_00, Date.new(2027, 4, 1) => 20_000_00 },
                 variation.month_series(@project.calendar))
  end

  test "an activity needs a name, dates, a spread and a cost that is not negative" do
    activity = @variation.variation_activities.new(amount_cents: 100_00, starts_on: Date.new(2027, 2, 1),
                                                   finishes_on: Date.new(2027, 1, 1), spread: "nope")
    assert_not activity.valid?
    messages = activity.errors.full_messages.to_sentence
    assert_match(/Name can't be blank/, messages)
    assert_match(/finish must be on or after its start date/, messages)
    assert_match(/Spread is not included/, messages)

    blank_cost = @variation.variation_activities.new(name: "No cost", amount_cents: nil,
                                                     starts_on: Date.new(2027, 1, 1),
                                                     finishes_on: Date.new(2027, 1, 31), spread: "even")
    assert_not blank_cost.valid?
    assert_match(/Enter the activity's cost/, blank_cost.errors.full_messages.to_sentence)

    negative = @variation.variation_activities.new(name: "Credit", amount_cents: -1,
                                                   starts_on: Date.new(2027, 1, 1),
                                                   finishes_on: Date.new(2027, 1, 31), spread: "even")
    assert_not negative.valid?
    assert_match(/cannot be negative/, negative.errors.full_messages.to_sentence)
  end
  test "removing one activity keeps the variation's sign and recalculates amount and window" do
    credit = add_variation(description: "Omitted joinery", amount_cents: -100_000_00,
                           starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 5, 31))
    glazing = add_activity(credit, "Glazing", 60_000_00, Date.new(2027, 3, 1), Date.new(2027, 4, 30))
    add_activity(credit, "Doors", 40_000_00, Date.new(2027, 4, 1), Date.new(2027, 5, 31))
    assert_equal(-100_000_00, credit.reload.amount_cents)
    assert_equal Date.new(2027, 3, 1), credit.starts_on
    assert_equal Date.new(2027, 5, 31), credit.finishes_on

    glazing.destroy!

    credit.reload
    assert_equal(-40_000_00, credit.amount_cents)
    assert_equal Date.new(2027, 4, 1), credit.starts_on
    assert_equal Date.new(2027, 5, 31), credit.finishes_on
    assert_equal({ Date.new(2027, 4, 1) => -20_000_00, Date.new(2027, 5, 1) => -20_000_00 },
                 credit.month_series(@project.calendar))
  end

  test "a negative variation with mixed activity shapes negates every activity to the cent" do
    credit = add_variation(description: "Omitted works", amount_cents: -160_000_00,
                           starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 5, 31))
    add_activity(credit, "Even", 100_000_00, Date.new(2027, 3, 1), Date.new(2027, 4, 30))
    add_activity(credit, "On date", 60_000_00, Date.new(2027, 5, 1), Date.new(2027, 5, 31),
                 spread: "on_date", occurs_on: Date.new(2027, 5, 15))

    credit.reload
    assert_equal(-160_000_00, credit.amount_cents)
    assert_equal({ Date.new(2027, 3, 1) => -50_000_00, Date.new(2027, 4, 1) => -50_000_00,
                   Date.new(2027, 5, 1) => -60_000_00 }, credit.month_series(@project.calendar))
  end
end
