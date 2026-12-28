# frozen_string_literal: true

require "test_helper"

class TradeTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Trade test #{SecureRandom.hex(3)}")
    @discipline = @project.trade_disciplines.find_by(code: "structure")
    @trade = @discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                        finishes_on: Date.new(2027, 3, 31))
  end

  test "an even monthly spread ties back to the total, to the cent" do
    @trade.set_cost!(amount_cents: 100_000_01, spread: "even")

    assert_equal 3, @trade.trade_costs.count
    assert_equal 100_000_01, @trade.total_cents
    assert_equal 100_000_01, @trade.trade_costs.sum(:amount_cents)
  end

  test "a whole-of-project amount is one row on its date" do
    @trade.set_cost!(amount_cents: 5_000_00, spread: "on_date", occurs_on: Date.new(2027, 2, 10))

    cost = @trade.trade_costs.sole
    assert_equal "project_total", cost.basis
    assert_equal Date.new(2027, 2, 10), cost.occurs_on
  end

  test "an s-curve starts slow, peaks in the middle and tails off, tying back to the total" do
    trade = @discipline.trades.create!(name: "S-curve trade", starts_on: Date.new(2027, 1, 1),
                                       finishes_on: Date.new(2027, 12, 31))

    trade.set_cost!(amount_cents: 120_000_00, spread: "s_curve")

    amounts = trade.trade_costs.order(:id).map(&:amount_cents)
    assert_equal 12, amounts.size
    assert_equal 120_000_00, amounts.sum
    assert_equal "s_curve", trade.reload.spread
    assert_includes 4..7, amounts.index(amounts.max), "the peak sits in the middle of the trade"
    assert_operator amounts.first, :<, amounts[2]
    assert_operator amounts[2], :<, amounts[5]
    assert_operator amounts.last, :<, amounts[5]
    assert_in_delta amounts.first, amounts.last, 1, "the curve falls away much as it started"
  end

  test "an s-curve splits an awkward amount to the exact cent" do
    trade = @discipline.trades.create!(name: "Odd curve", starts_on: Date.new(2027, 1, 1),
                                       finishes_on: Date.new(2027, 8, 31))

    trade.set_cost!(amount_cents: 100_000_01, spread: "s_curve")

    assert_equal 100_000_01, trade.trade_costs.sum(:amount_cents)
  end

  test "an s-curve on a single-month trade puts the money in that month" do
    trade = @discipline.trades.create!(name: "One month curve", starts_on: Date.new(2027, 1, 1),
                                       finishes_on: Date.new(2027, 1, 31))

    trade.set_cost!(amount_cents: 50_000_00, spread: "s_curve")

    assert_equal [ 50_000_00 ], trade.trade_costs.map(&:amount_cents)
  end

  test "a trade records which spread its money was laid down with" do
    @trade.set_cost!(amount_cents: 100_000_00, spread: "even")
    assert_equal "even", @trade.reload.spread

    @trade.set_cost!(amount_cents: 100_000_00, spread: "s_curve")
    assert_equal "s_curve", @trade.reload.spread

    @trade.set_cost!(amount_cents: 100_000_00, spread: "on_date", occurs_on: Date.new(2027, 2, 10))
    assert_equal "on_date", @trade.reload.spread

    @trade.set_cost!(amount_cents: 100_000_00, spread: "something-else")
    assert_equal "even", @trade.reload.spread
  end

  test "re-setting the cost replaces it rather than adding to it" do
    @trade.set_cost!(amount_cents: 100_000_00)
    @trade.set_cost!(amount_cents: 30_000_00)

    assert_equal 30_000_00, @trade.reload.total_cents
  end

  test "working days span the trade's dates on the project calendar" do
    # 4 Jan to 31 Mar 2027 on a Mon–Fri calendar.
    assert_operator @trade.working_days, :>, 55

    @trade.set_cost!(amount_cents: 300_000_00)
    assert_equal 3, @project.project_periods.count, "one period per month the money touches"
  end

  test "a finish before the start is refused" do
    @trade.finishes_on = Date.new(2027, 1, 1)

    assert_not @trade.valid?
    assert_includes @trade.errors[:finishes_on], "must be on or after the start date"
  end
end

# A delay is a kind of lost time on a scenario: weather today, more kinds later.
class ProjectDelayTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Delay kind #{SecureRandom.hex(3)}")
  end

  test "weather is the first kind and it is the default" do
    delay = @project.delays.create!(starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 29), days_lost: 3)

    assert_equal "weather", delay.kind
    assert_equal "Weather", delay.kind_label
  end

  test "every listed delay kind is accepted and labelled" do
    expected = {
      "weather" => "Weather",
      "sequencing_changes" => "Sequencing changes",
      "onsite_delays" => "Onsite delays",
      "loss_of_productivity" => "Loss of productivity",
      "construction_methodology_change" => "Construction methodology change",
      "latent_conditions" => "Latent conditions (rock, asbestos)",
      "approved_variations" => "Approved variations"
    }
    assert_equal expected.keys, ProjectDelay::KINDS
    assert_equal expected, ProjectDelay::KIND_LABELS

    expected.each do |kind, label|
      delay = @project.delays.new(kind: kind, starts_on: Date.new(2027, 1, 4),
                                  finishes_on: Date.new(2027, 1, 29), days_lost: 2)
      assert delay.valid?, "#{kind}: #{delay.errors.full_messages.to_sentence}"
      assert_equal label, delay.kind_label
    end
  end

  test "a kind that is not on the list is refused" do
    delay = @project.delays.new(kind: "alien-invasion", starts_on: Date.new(2027, 1, 4),
                                 finishes_on: Date.new(2027, 1, 29), days_lost: 3)

    assert_not delay.valid?
    assert_includes delay.errors[:kind], "is not included in the list"
  end

  test "half a day is allowed, and a quarter is not" do
    half = @project.delays.new(kind: "weather", starts_on: Date.new(2027, 1, 4),
                                finishes_on: Date.new(2027, 1, 29), days_lost: 2.5)
    assert half.valid?, half.errors.full_messages.to_sentence
    assert_equal "2.5 days", half.days_label

    quarter = @project.delays.new(kind: "weather", starts_on: Date.new(2027, 1, 4),
                                   finishes_on: Date.new(2027, 1, 29), days_lost: 0.25)
    assert_not quarter.valid?
    assert_includes quarter.errors[:days_lost].join, "whole or half day"
  end

  test "a single day reads as one day" do
    delay = @project.delays.create!(starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 29), days_lost: 1)

    assert_equal "1 day", delay.days_label
  end

  test "delay days add up across the project's delays" do
    @project.delays.create!(starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 29), days_lost: 3)
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 26), days_lost: 2)

    assert_equal 5, @project.reload.delay_days
  end

  def make_trade(discipline, name)
    discipline.trades.create!(name: name, starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 6, 30))
  end

  test "a delay can be recorded against one trade only" do
    structure = @project.trade_disciplines.find_by!(code: "structure")
    fit_out = @project.trade_disciplines.find_by!(code: "fit-out")
    one = make_trade(structure, "Formwork")
    sibling = make_trade(structure, "Concrete")
    elsewhere = make_trade(fit_out, "Joinery")

    delay = @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                                    days_lost: 4, scope: "trade", trade: one)

    assert_equal 4, delay.days_for(one)
    assert_equal 0, delay.days_for(sibling), "a sibling trade in the same discipline is untouched"
    assert_equal 0, delay.days_for(elsewhere)
    assert_equal one.name, delay.applies_to_label
  end

  test "a trade-scoped delay needs a trade from the same project" do
    structure = @project.trade_disciplines.find_by!(code: "structure")
    mine = make_trade(structure, "Formwork")
    other_project = Project.create!(organization: organizations(:acme), name: "Other #{SecureRandom.hex(3)}")
    theirs = other_project.trade_disciplines.find_by!(code: "structure").trades.create!(name: "Theirs")

    missing = @project.delays.new(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                                  days_lost: 2, scope: "trade")
    assert_not missing.valid?
    assert_includes missing.errors[:trade].join, "is required when the delay is for one trade"

    foreign = @project.delays.new(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                                  days_lost: 2, scope: "trade", trade: theirs)
    assert_not foreign.valid?
    assert_includes foreign.errors[:trade], "belongs to another cash flow"

    wrong_scope = @project.delays.new(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                                      days_lost: 2, scope: "project", trade: mine)
    assert_not wrong_scope.valid?
    assert_includes wrong_scope.errors[:trade].join, "must be blank unless the delay is for one trade"
  end

  test "removing a trade removes the delays recorded against it" do
    structure = @project.trade_disciplines.find_by!(code: "structure")
    trade = make_trade(structure, "Formwork")
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 2, scope: "trade", trade: trade)

    assert_difference -> { ProjectDelay.count }, -1 do
      trade.destroy!
    end
  end
end
