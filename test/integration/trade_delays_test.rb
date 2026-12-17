# frozen_string_literal: true

require "test_helper"

# Delays recorded against one trade, from that trade's own panel — the same event
# the project page records, scoped to the trade.
class TradeDelaysTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Trade delay job #{SecureRandom.hex(3)}", currency: "AUD")
    @discipline = @project.trade_disciplines.find_by!(code: "structure")
    @trade = @discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                        finishes_on: Date.new(2027, 6, 30))
    @trade.set_cost!(amount_cents: 600_000_00)
    @peer = @discipline.trades.create!(name: "Concrete", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 6, 30))
    @peer.set_cost!(amount_cents: 300_000_00)
  end

  test "the trade page carries a delays panel with a form" do
    sign_in_as @admin

    get project_trade_path(@project, @trade)

    assert_response :success
    assert_select "h2", text: /Delays — days actually lost/
    assert_select "form[action=?] input[name='project_delay[days_lost]']", project_trade_delays_path(@project, @trade)
    assert_select "form[action=?] input[type=submit][value='Record delay']", project_trade_delays_path(@project, @trade)
    assert_select "select[name='project_delay[scope]']", count: 0
  end

  test "delay effect options are named Extend PC Date and Hold PC Date on every delay form" do
    sign_in_as @admin

    get cash_flow_view_path(@project)
    assert_select "select[name='project_delay[method]'] option[value=stretch]", text: "Extend PC Date"
    assert_select "select[name='project_delay[method]'] option[value=shift]", text: "Hold PC Date"
    assert_select "select[name='project_delay[kind]'] option", count: ProjectDelay::KINDS.size
    ProjectDelay::KIND_LABELS.each_value do |label|
      assert_select "select[name='project_delay[kind]'] option", text: label
    end

    get project_trade_path(@project, @trade)
    assert_select "select[name='project_delay[method]'] option[value=stretch]", text: "Extend PC Date"
    assert_select "select[name='project_delay[method]'] option[value=shift]", text: "Hold PC Date"
    assert_select "select[name='project_delay[kind]'] option", count: ProjectDelay::KINDS.size

    post project_trade_delays_path(@project, @trade), params: {
      project_delay: { kind: "weather", label: "Held rain", starts_on: "2027-02-01",
                       finishes_on: "2027-02-28", days_lost: 5, method: "shift" }
    }
    follow_redirect!
    assert_select "li", text: /Hold PC Date/

    get cash_flow_view_path(@project)
    assert_select "li", text: /Hold PC Date/
  end

  test "recording a delay on the trade page stretches only that trade" do
    sign_in_as @admin

    post project_trade_delays_path(@project, @trade), params: {
      project_delay: { kind: "weather", label: "March rain", starts_on: "2027-02-01",
                       finishes_on: "2027-02-28", days_lost: 5, method: "stretch" }
    }

    assert_redirected_to project_trade_path(@project, @trade)
    delay = @project.delays.sole
    assert_equal "trade", delay.scope
    assert_equal @trade, delay.trade
    assert_match(/Weather delay recorded: 5 days/, flash[:notice])

    result = CashFlowForecast.new(@project.reload).call
    rows = result.rows.index_by { |row| row.trade }
    assert_equal 5, rows[@trade].delay_days
    assert_equal 0, rows[@peer].delay_days
    assert_equal result.baseline_total_cents, result.forecast_total_cents

    follow_redirect!
    assert_select "li", text: /March rain/
    assert_select "li", text: /this trade/
    assert_select "form[action=?] button", project_trade_delay_path(@project, @trade, delay), text: "Remove"
  end

  test "a trade delay with an impossible span is refused and nothing is saved" do
    sign_in_as @admin

    post project_trade_delays_path(@project, @trade), params: {
      project_delay: { kind: "weather", starts_on: "2027-02-10", finishes_on: "2027-02-01",
                       days_lost: 5, method: "stretch" }
    }

    assert_redirected_to project_trade_path(@project, @trade)
    assert_match(/must be on or after the start/, flash[:alert])
    assert_equal 0, @project.delays.count
  end

  test "a trade delay is removed from the trade page" do
    delay = @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                                    days_lost: 3, scope: "trade", trade: @trade)
    sign_in_as @admin

    delete project_trade_delay_path(@project, @trade, delay)

    assert_redirected_to project_trade_path(@project, @trade)
    assert_equal 0, @project.delays.count
  end

  test "another trade's delay cannot be removed from this trade's page" do
    delay = @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                                    days_lost: 3, scope: "trade", trade: @peer)
    sign_in_as @admin

    delete project_trade_delay_path(@project, @trade, delay)

    assert_response :not_found
    assert ProjectDelay.exists?(delay.id)
  end

  test "the project page still records whole-project delays and names the trade on a trade delay" do
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 3, scope: "trade", trade: @trade)
    sign_in_as @admin

    post project_delays_path(@project), params: {
      project_delay: { kind: "weather", starts_on: "2027-03-01", finishes_on: "2027-03-31",
                       days_lost: 2, scope: "project", method: "stretch" }
    }
    assert_equal 1, @project.delays.where(scope: "project").count

    get cash_flow_view_path(@project)
    assert_response :success
    assert_select "li", text: /Formwork/
    assert_select "li", text: /all trades/
  end

  test "a member with project access can record a trade delay" do
    member = users(:verified_user)
    @project.project_memberships.create!(user: member)
    sign_in_as member

    post project_trade_delays_path(@project, @trade), params: {
      project_delay: { kind: "weather", starts_on: "2027-02-01", finishes_on: "2027-02-28",
                       days_lost: 2, method: "stretch" }
    }

    assert_equal 1, @project.delays.where(scope: "trade").count
  end
end
