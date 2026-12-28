# frozen_string_literal: true

require "test_helper"

# A project's cash flows: named views with their own stance; a new project starts
# with none, the first becomes default, the last one can't be removed and removing
# the default promotes another.
class CashFlowTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Cash flow #{SecureRandom.hex(3)}")
  end

  def create_first(name: "Balanced", stance: "balanced", **extra)
    @project.cash_flows.create!({ name: name, forecast_stance: stance }.merge(extra))
  end

  test "a new project starts with no cash flow; its first one becomes the default" do
    assert @project.cash_flows.empty?
    assert_nil @project.default_cash_flow

    first = create_first
    assert first.default?
    assert_equal first, @project.default_cash_flow
    assert_equal "balanced", first.forecast_stance
    assert_equal 2.5, first.contingency_pct.to_f
    assert first.include_provisional_sums
    assert_equal "Balanced", first.stance_label

    second = create_first(name: "Aggressive", stance: "aggressive")
    assert_not second.default?
    assert_equal first, @project.default_cash_flow
  end

  test "a preset stance fills the allowance and provisional sums; custom keeps them" do
    create_first
    aggressive = create_first(name: "Aggressive", stance: "aggressive")
    assert_equal 0.0, aggressive.contingency_pct.to_f
    assert_not aggressive.include_provisional_sums

    conservative = create_first(name: "Conservative", stance: "conservative")
    assert_equal 5.0, conservative.contingency_pct.to_f
    assert conservative.include_provisional_sums

    custom = create_first(name: "Custom", stance: "custom", contingency_pct: 12.5, include_provisional_sums: false)
    assert_equal 12.5, custom.contingency_pct.to_f
    assert_not custom.include_provisional_sums
  end

  test "name is required and unique per project, ignoring case" do
    assert_not @project.cash_flows.new(name: "", forecast_stance: "balanced").valid?
    create_first

    duplicate = @project.cash_flows.new(name: "balanced", forecast_stance: "balanced")
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:name], "has already been taken"

    other = Project.create!(organization: organizations(:acme), name: "Other #{SecureRandom.hex(3)}")
    assert other.cash_flows.new(name: "Balanced", forecast_stance: "balanced").valid?
  end

  test "a newly added cash flow is not the default" do
    first = create_first
    second = create_first(name: "Aggressive", stance: "aggressive")

    assert_not second.default?
    assert first.default?
    assert_equal "Balanced", @project.default_cash_flow.name
  end

  test "making a cash flow default switches the flag to it alone" do
    balanced = create_first
    aggressive = create_first(name: "Aggressive", stance: "aggressive")

    aggressive.make_default!

    assert aggressive.reload.default?
    assert_not balanced.reload.default?
    assert_equal aggressive, @project.default_cash_flow
  end

  test "the last cash flow can be removed and its plan data is wiped" do
    balanced = create_first
    @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "FRP", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 26)
    ).set_cost!(amount_cents: 100_000_00)

    assert balanced.destroy

    assert_empty @project.cash_flows.reload
    assert_nil @project.default_cash_flow
    assert_equal 0, @project.cash_flows.count
    assert_empty TradeDiscipline.where.not(cash_flow_id: balanced.id)
    assert_equal 0, Trade.count
    assert_equal 0, TradeCost.count
  end

  test "removing the default promotes the oldest remaining cash flow" do
    balanced = create_first
    aggressive = create_first(name: "Aggressive", stance: "aggressive")
    conservative = create_first(name: "Conservative", stance: "conservative")

    assert balanced.destroy

    assert aggressive.reload.default?, "the oldest remaining becomes default"
    assert_not conservative.reload.default?
  end

  test "removing a non-default cash flow leaves the default alone" do
    balanced = create_first
    aggressive = create_first(name: "Aggressive", stance: "aggressive")

    assert aggressive.destroy
    assert balanced.reload.default?
    assert_equal 1, @project.cash_flows.count
  end

  test "defaults and make_default are per owner" do
    admin = users(:admin_user)
    member = users(:verified_user)
    member.project_memberships.create!(project: @project)

    admin_flow = @project.cash_flows.create!(name: "Admin default", forecast_stance: "balanced", owner: admin)
    member_flow = @project.cash_flows.create!(name: "Member default", forecast_stance: "conservative", owner: member)
    member_second = @project.cash_flows.create!(name: "Member second", forecast_stance: "aggressive", owner: member)

    assert admin_flow.default?
    assert member_flow.default?
    assert_not member_second.default?

    member_second.make_default!
    assert member_second.reload.default?
    assert_not member_flow.reload.default?
    assert admin_flow.reload.default?, "another owner's default is untouched"

    assert member_second.destroy
    assert member_flow.reload.default?, "removing an owner's default promotes their oldest remaining flow"
    assert admin_flow.reload.default?, "another owner's default is untouched"
  end

  test "the owner must belong to the project's organization" do
    flow = @project.cash_flows.new(name: "Foreign owned", forecast_stance: "balanced",
                                   owner: users(:other_user))
    assert_not flow.valid?
    assert_includes flow.errors[:owner], "must belong to the project's organization"
  end

  test "saving a cash flow clears the project's stored summary" do
    flow = create_first
    @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "FRP", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 26)
    ).set_cost!(amount_cents: 100_000_00)
    @project.summary_data
    assert @project.reload.summary.present?

    flow.update!(forecast_stance: "conservative")

    assert_equal({}, @project.reload.summary, "the projects list recomputes with the new stance")
  end
end
