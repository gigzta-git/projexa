# frozen_string_literal: true

require "test_helper"

# The trade's own costed, dated activities: added, edited and removed on the trade,
# capped by the trade's total, moving its dates and its month-by-month cash.
class TradeActivitiesTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:admin_user)
    @project = Project.create!(organization: organizations(:acme), name: "Activities #{SecureRandom.hex(3)}")
    @discipline = @project.trade_disciplines.find_by(code: "structure")
    @trade = @discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                        finishes_on: Date.new(2027, 3, 31))
    @trade.set_cost!(amount_cents: 600_000_00, spread: "even")
  end

  def activity_params(overrides = {})
    { trade_activity: { name: "Levels 1-2", amount: "240,000", starts_on: "2027-01-04",
                        finishes_on: "2027-02-28", spread: "even" }.merge(overrides) }
  end

  def monthly(trade = @trade)
    trade.trade_costs.monthly.joins(:project_period).order("project_periods.starts_on")
         .pluck("project_periods.starts_on", :amount_cents).to_h
  end

  test "activities are added from the inline line on Trade disciplines with the trade defaults" do
    get project_trade_path(@project, @trade)
    assert_response :success
    assert_select "a[href=?][aria-label='Back'][data-controller='go-back'][data-action='click->go-back#back']",
                  project_trade_disciplines_path(@project)
    assert_select "section#activities", count: 0
    assert_select "form[action=?]", project_trade_activities_path(@project, @trade), count: 0

    get project_trade_disciplines_path(@project, query: "Formwork")
    assert_response :success
    assert_select "button[data-details-toggle-id-value='trade-add-activity-#{@trade.id}'][aria-label='Add activity']"
    assert_select "tr#trade-activity-add-#{@trade.id} form[action=?]", project_trade_activities_path(@project, @trade)
    assert_select "tr#trade-activity-add-#{@trade.id} input[name='trade_activity[amount]'][value=?]", "600000.00"
    assert_select "tr#trade-activity-add-#{@trade.id} input[name='trade_activity[starts_on]'][value=?]", "2027-01-04"
    assert_select "tr#trade-activity-add-#{@trade.id} input[name='trade_activity[finishes_on]'][value=?]", "2027-03-31"
    assert_select "tr#trade-activity-add-#{@trade.id} select[name='trade_activity[spread]'] option[selected][value='even']"
  end

  test "activity names on the trade page and expanded trade lists link to the activity" do
    activity = @trade.trade_activities.create!(name: "Test activity", amount_cents: 100_000_00,
                                               starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 28),
                                               spread: "even")

    expected = edit_project_trade_activity_path(@project, @trade, activity)

    get project_trade_path(@project, @trade)
    assert_select "a[href=?]", expected, count: 0, message: "the trade page no longer lists activities"

    get project_trade_disciplines_path(@project)
    link = css_select("a").find { |anchor| anchor.text.include?("Test activity") }
    assert link, "expected the expanded trade list to link the activity name"
    assert_includes link["href"], expected
  end

  test "adding an activity splits the trade's cash inside its total" do
    assert_difference -> { TradeActivity.count }, 1 do
      post project_trade_activities_path(@project, @trade), params: activity_params
    end

    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    activity = @trade.trade_activities.sole
    assert_equal 240_000_00, activity.amount_cents
    assert_equal "even", activity.spread

    trade = @trade.reload
    assert_equal 600_000_00, trade.total_cents, "the trade's total is unchanged"
    assert_equal Date.new(2027, 1, 4), trade.starts_on
    assert_equal Date.new(2027, 2, 28), trade.finishes_on
    # Activity 240k over Jan-Feb (120k each); remainder 360k over the same span (180k each).
    assert_equal({ Date.new(2027, 1, 1) => 300_000_00, Date.new(2027, 2, 1) => 300_000_00 }, monthly(trade))
    assert AuditEvent.exists?(auditable_type: "TradeActivity", auditable_id: activity.id, kind: "created",
                              user_id: users(:admin_user).id)

    follow_redirect!
    assert_select "tr[data-trade-activity-row]", text: /Levels 1-2/
    assert_select "tr[data-trade-activity-row]", text: /\$240,000\.00/
  end

  test "an activity that would go over the trade's total is refused" do
    assert_no_difference -> { TradeActivity.count } do
      post project_trade_activities_path(@project, @trade),
           params: activity_params(name: "Too much", amount: "700,000")
    end

    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_match(/more than the trade's total of \$600,000\.00/, flash[:alert])
    assert_equal 600_000_00, @trade.reload.total_cents
  end

  test "an unreadable cost is refused with a readable message" do
    assert_no_difference -> { TradeActivity.count } do
      post project_trade_activities_path(@project, @trade), params: activity_params(amount: "about a lot")
    end

    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_match(/cost could not be read/, flash[:alert])
  end

  test "editing and removing an activity re-lays the trade's money" do
    post project_trade_activities_path(@project, @trade), params: activity_params
    activity = @trade.trade_activities.sole

    get edit_project_trade_activity_path(@project, @trade, activity)
    assert_response :success
    assert_select "a[aria-label='Back'][data-controller='go-back'][data-action='click->go-back#back'][href=?]",
                  project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_select "input[name='trade_activity[amount]'][value=?]", "240000.00"

    patch project_trade_activity_path(@project, @trade, activity),
          params: activity_params(name: "Levels 1-2 revised", amount: "300,000", spread: "s_curve")
    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    activity.reload
    assert_equal "Levels 1-2 revised", activity.name
    assert_equal 300_000_00, activity.amount_cents
    assert_equal "s_curve", activity.spread
    assert_equal 600_000_00, @trade.reload.total_cents

    assert_difference -> { TradeActivity.count }, -1 do
      delete project_trade_activity_path(@project, @trade, activity)
    end
    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_equal 600_000_00, @trade.reload.total_cents, "the trade keeps its money as trade-level total"
  end

  test "lowering the trade's total below its activities flags the trade as over" do
    post project_trade_activities_path(@project, @trade),
         params: activity_params(name: "Whole trade", amount: "600,000")
    activity = @trade.trade_activities.sole

    patch project_trade_path(@project, @trade),
          params: { trade: { name: "Formwork", trade_discipline_id: @discipline.id,
                             amount: "400,000", spread: "even" } }
    assert_redirected_to project_path(@project)

    trade = @trade.reload
    assert_equal 400_000_00, trade.budget_cents
    assert_equal 600_000_00, trade.total_cents
    assert trade.over_budget?

    get project_trade_path(@project, trade)
    assert_response :success
    assert_select "p", text: /over its total of \$400,000\.00 by \$200,000\.00/
    assert_select "a", text: "Edit trade"
    assert_select "form[action=?] input[type=submit][value='Remove']", project_trade_activity_path(@project, trade, activity), count: 0

    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_select "td#summary-trade-total-#{trade.id}.summary-trade-over-budget", text: /over by \$200,000\.00/

    # Reducing an activity while over is allowed; bumping one up is not.
    patch project_trade_activity_path(@project, trade, activity),
          params: activity_params(name: "Whole trade", amount: "650,000")
    assert_response :unprocessable_entity
    assert_equal 600_000_00, activity.reload.amount_cents

    patch project_trade_activity_path(@project, trade, activity),
          params: activity_params(name: "Whole trade", amount: "400,000")
    assert_redirected_to project_trade_disciplines_path(@project, open_trade: trade.id)
    assert_not trade.reload.over_budget?
    assert_equal 400_000_00, trade.total_cents
  end

  test "editing a trade with activities keeps the total as a cap and hides its dates" do
    post project_trade_activities_path(@project, @trade), params: activity_params

    get edit_project_trade_path(@project, @trade)
    assert_response :success
    assert_select "input[name='trade[starts_on]']", count: 0
    assert_select "input[name='trade[finishes_on]']", count: 0
    assert_match(/come from the trade's activities/, response.body)
    assert_select "input[name='trade[amount]'][value=?]", "600000.00"

    # Posting dates back does not override the span of the activities.
    patch project_trade_path(@project, @trade),
          params: { trade: { name: "Formwork", trade_discipline_id: @discipline.id, amount: "500,000",
                             spread: "even", starts_on: "2027-06-01", finishes_on: "2027-06-30" } }
    assert_redirected_to project_path(@project)
    trade = @trade.reload
    assert_equal Date.new(2027, 1, 4), trade.starts_on
    assert_equal Date.new(2027, 2, 28), trade.finishes_on
    assert_equal 500_000_00, trade.budget_cents, "the total becomes the cap; the remainder shrinks"
    assert_equal 500_000_00, trade.total_cents
  end

  test "the Summary grid lists a trade's activities and unallocated money under the trade on both sides" do
    post project_trade_activities_path(@project, @trade), params: activity_params
    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)

    get summary_project_path(@project)
    assert_response :success
    assert_select "tr[data-trade-activity-row] p", text: "Levels 1-2"
    assert_select "tr[data-trade-activity-row]", text: /04 Jan 27 → 28 Feb 27/
    assert_select "tr[data-trade-remainder-row] p", text: "Unallocated"
    assert_select "tr[data-trade-activity-row] td", text: /\$120,000\.00/
    assert_select "tr[data-trade-remainder-row] td", text: /\$180,000\.00/
    # The activity row sits directly after its trade row.
    assert_match(/summary-trade-#{@trade.id}.*data-trade-activity-row/m, response.body)

    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_select "tr[data-trade-activity-row] p", text: "Levels 1-2"
    assert_select "tr[data-trade-remainder-row] p", text: "Unallocated"
    assert_select "tr[data-trade-activity-row] td", text: /\$120,000\.00/
  end

  test "removing a trade with activities removes them and its costs" do
    post project_trade_activities_path(@project, @trade), params: activity_params
    assert_equal 1, @trade.trade_activities.count

    assert_difference -> { Trade.count }, -1 do
      delete project_trade_path(@project, @trade)
    end
    assert_redirected_to project_path(@project)
    assert_equal 0, TradeActivity.where(trade_id: @trade.id).count
    assert_equal 0, TradeCost.where(trade_id: @trade.id).count
  end

  test "the Summary grid is read-only for a trade whose cash comes from activities" do
    post project_trade_activities_path(@project, @trade), params: activity_params
    before = monthly(@trade.reload)

    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_select "[data-controller='inline-cell']", count: 0
    assert_select "form[action=?]", adjust_month_project_trade_path(@project, @trade), count: 0

    patch adjust_month_project_trade_path(@project, @trade),
          params: { month: "2027-02-01", amount: "10,000" }
    assert_redirected_to summary_project_path(@project, side: "baseline")
    assert_match(/comes from its activities/, flash[:alert])
    assert_equal before, monthly(@trade.reload)
  end

  test "another organization's trade activity is not reachable" do
    other = organizations(:globex).projects.create!(name: "Globex activities")
    trade = other.trade_disciplines.first.trades.create!(name: "X", starts_on: Date.new(2027, 1, 4),
                                                         finishes_on: Date.new(2027, 1, 29))
    trade.set_cost!(amount_cents: 50_000_00)
    post project_trade_activities_path(other, trade), params: activity_params

    assert_response :not_found
  end

  test "inline start and finish dates save from the activity row" do
    activity = @trade.trade_activities.create!(name: "Awaiting dates", amount_cents: 100_000_00, spread: "even")
    return_to = project_trade_disciplines_path(@project)

    get project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_response :success
    assert_select "tr[data-trade-activity-row='#{activity.id}'] form.inline-date-form[action=?]",
                  project_trade_activity_path(@project, @trade, activity)
    assert_select "tr[data-trade-activity-row='#{activity.id}'] input[type='date'][name='trade_activity[starts_on]']"
    assert_select "tr[data-trade-activity-row='#{activity.id}'] input[type='date'][name='trade_activity[finishes_on]']"

    patch project_trade_activity_path(@project, @trade, activity), params: {
      trade_activity: { starts_on: "2027-02-01", finishes_on: "2027-03-31" },
      return_to: return_to, inline_dates: "1"
    }

    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    activity.reload
    assert_equal Date.new(2027, 2, 1), activity.starts_on
    assert_equal Date.new(2027, 3, 31), activity.finishes_on
    assert_equal 100_000_00, activity.amount_cents
    assert_equal Date.new(2027, 2, 1), @trade.reload.starts_on
    assert_equal Date.new(2027, 3, 31), @trade.finishes_on
    assert_equal 600_000_00, @trade.total_cents
  end

  test "inline date edits with a finish before the start come back with an error" do
    activity = @trade.trade_activities.create!(name: "Dated", amount_cents: 100_000_00,
                                               starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 3, 31),
                                               spread: "even")

    patch project_trade_activity_path(@project, @trade, activity), params: {
      trade_activity: { starts_on: "2027-04-01", finishes_on: "2027-03-31" },
      return_to: project_trade_disciplines_path(@project), inline_dates: "1"
    }

    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_match(/finish must be on or after/i, flash[:alert])
    assert_equal Date.new(2027, 2, 1), activity.reload.starts_on
    assert_equal Date.new(2027, 3, 31), activity.finishes_on
  end
end
