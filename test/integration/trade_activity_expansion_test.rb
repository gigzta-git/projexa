# frozen_string_literal: true

require "test_helper"

# Activities under a trade expand from the trade lists (Trade disciplines and one
# discipline) so they can be read, edited, removed or added from there, and edits
# return to the list they were opened from.
class TradeActivityExpansionTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:admin_user)
    @project = Project.create!(organization: organizations(:acme), name: "Expansion #{SecureRandom.hex(3)}")
    @discipline = @project.trade_disciplines.find_by(code: "structure")
    @trade = @discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 3, 31))
    @trade.set_cost!(amount_cents: 600_000_00, spread: "even")
    @activity = @trade.trade_activities.create!(name: "Levels 1-2", amount_cents: 240_000_00,
                                                starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 28),
                                                spread: "even")
    @empty_trade = @discipline.trades.create!(name: "Precast", starts_on: Date.new(2027, 1, 4),
                                              finishes_on: Date.new(2027, 3, 31))
    @empty_trade.set_cost!(amount_cents: 100_000_00, spread: "even")
  end

  def activity_params(overrides = {})
    { trade_activity: { name: "Levels 1-2", amount: "240,000", starts_on: "2027-01-04",
                        finishes_on: "2027-02-28", spread: "even" }.merge(overrides) }
  end

  test "Trade disciplines expands a trade with activities and leaves an empty trade plain" do
    get project_trade_disciplines_path(@project)
    assert_response :success

    assert_select "button[data-disclosure-id=?][aria-controls=?]", @trade.id.to_s,
                  "trade-activities-#{@trade.id}"
    assert_select "tr#trade-activities-#{@trade.id}[hidden]"
    assert_select "#trade-activities-#{@trade.id}", text: /Levels 1-2/
    assert_select "#trade-activities-#{@trade.id}", text: /\$240,000\.00/
    assert_select "#trade-activities-#{@trade.id} a[href=?]",
                  edit_project_trade_activity_path(@project, @trade, @activity,
                                                   return_to: project_trade_disciplines_path(@project)),
                  text: "Edit"
    assert_select "#trade-activities-#{@trade.id} a[href=?]", project_trade_path(@project, @trade, anchor: "activities"),
                  text: "Add activity"

    assert_select "button[aria-controls=?]", "trade-activities-#{@empty_trade.id}", count: 0
    assert_select "tr#trade-activities-#{@empty_trade.id}", count: 0
  end

  test "a single discipline page expands the trade's activities too" do
    get project_trade_discipline_path(@project, @discipline)
    assert_response :success

    assert_select "button[aria-controls=?]", "trade-activities-#{@trade.id}"
    assert_select "tr#trade-activities-#{@trade.id}[hidden] td[colspan='5']", count: 1
    assert_select "#trade-activities-#{@trade.id}", text: /Levels 1-2/
    assert_select "#trade-activities-#{@trade.id} a[href*=?]", "return_to", text: /Levels 1-2/, count: 1
    assert_select "#trade-activities-#{@trade.id} a[href*=?]", "return_to", count: 2
    assert_select "button[aria-controls=?]", "trade-activities-#{@empty_trade.id}", count: 0
  end

  test "a client sees the activities read-only, with no Edit, Remove or Add controls" do
    client = organizations(:acme).users.create!(username: "expansion_client", email: "expansion_client@example.com",
                                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*",
                                                role: :client)
    client.project_memberships.create!(project: @project)
    sign_in_as client

    get project_trade_disciplines_path(@project)
    assert_response :success
    assert_select "#trade-activities-#{@trade.id}", text: /Levels 1-2/
    assert_select "#trade-activities-#{@trade.id} a", text: /Edit|Add activity/, count: 0
    assert_select "#trade-activities-#{@trade.id} button", count: 0

    get project_trade_discipline_path(@project, @discipline)
    assert_response :success
    assert_select "#trade-activities-#{@trade.id}", text: /Levels 1-2/
    assert_select "#trade-activities-#{@trade.id} a", text: /Edit|Add activity/, count: 0
  end

  test "editing or removing an activity from a list returns to that list" do
    return_to = project_trade_disciplines_path(@project)

    get edit_project_trade_activity_path(@project, @trade, @activity, return_to: return_to)
    assert_response :success
    assert_select "a[href=?]", return_to
    assert_select "input[name='return_to'][value=?]", return_to

    patch project_trade_activity_path(@project, @trade, @activity, return_to: return_to),
          params: activity_params(name: "Levels 1-2 revised")
    assert_redirected_to return_to
    assert_equal "Levels 1-2 revised", @activity.reload.name

    # A validation failure keeps the return path in the form.
    patch project_trade_activity_path(@project, @trade, @activity, return_to: return_to),
          params: activity_params(amount: "900,000")
    assert_response :unprocessable_entity
    assert_select "input[name='return_to'][value=?]", return_to

    assert_difference -> { TradeActivity.count }, -1 do
      delete project_trade_activity_path(@project, @trade, @activity, return_to: return_to)
    end
    assert_redirected_to return_to
  end

  test "an external return_to is ignored in favour of the trade page" do
    patch project_trade_activity_path(@project, @trade, @activity, return_to: "https://evil.example/phish"),
          params: activity_params(name: "Still safe")
    assert_redirected_to project_trade_path(@project, @trade)

    patch project_trade_activity_path(@project, @trade, @activity, return_to: "//evil.example/phish"),
          params: activity_params(name: "Still safe")
    assert_redirected_to project_trade_path(@project, @trade)
  end
end
