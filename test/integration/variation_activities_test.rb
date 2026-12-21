# frozen_string_literal: true

require "test_helper"

# A variation's own costed, dated activities: the variation's amount is their total
# (sign kept), its window their span, and the Summary page lists them under it.
class VariationActivitiesTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Variation activities #{SecureRandom.hex(3)}", currency: "AUD")
    @discipline = @project.trade_disciplines.find_by!(code: "structure")
    @trade = @discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                        finishes_on: Date.new(2027, 4, 30))
    @trade.set_cost!(amount_cents: 600_000_00) # 150k in each of Jan-Apr
    @variation = add_variation
  end

  def sign_in_admin
    sign_in_as @admin
  end

  def add_variation(attributes = {})
    @project.project_variations.create!({
      description: "Extra facade glazing", amount_cents: 85_000_00,
      starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 5, 31), effect: "hold_pc"
    }.merge(attributes))
  end

  def activity_params(overrides = {})
    { variation_activity: { name: "Glazing", amount: "40,000", starts_on: "2027-03-01",
                            finishes_on: "2027-04-30", spread: "even" }.merge(overrides) }
  end

  def add_activity(variation: @variation, **attributes)
    post project_variation_activities_path(@project, variation), params: activity_params(attributes)
    variation.variation_activities.order(:id).last
  end

  test "the project page links a variation to its own page with an Activities form" do
    sign_in_admin

    get cash_flow_view_path(@project)
    assert_select "section#variations a[href=?]", project_variation_path(@project, @variation),
                  text: "Extra facade glazing"

    get project_variation_path(@project, @variation)
    assert_response :success
    assert_select "h1", text: /Extra facade glazing/
    assert_select "h2", text: "Activities"
    assert_select "p", text: /No activities — this variation's amount spreads evenly across its window\./
    assert_select "form[action=?]", project_variation_activities_path(@project, @variation)
    assert_select "input[name='variation_activity[amount]'][value=?]", "85000.00"
    assert_select "input[name='variation_activity[starts_on]'][value=?]", "2027-03-01"
    assert_select "input[name='variation_activity[finishes_on]'][value=?]", "2027-05-31"
    assert_select "select[name='variation_activity[spread]'] option[selected][value='even']"
  end

  test "adding an activity makes the variation's amount its cost and its window its dates" do
    sign_in_admin

    assert_difference -> { VariationActivity.count }, 1 do
      post project_variation_activities_path(@project, @variation), params: activity_params
    end
    assert_redirected_to project_variation_path(@project, @variation)
    assert_match(/Activity 'Glazing' added/, flash[:notice])

    activity = @variation.variation_activities.sole
    assert_equal 40_000_00, activity.amount_cents
    variation = @variation.reload
    assert_equal 40_000_00, variation.amount_cents
    assert_equal Date.new(2027, 3, 1), variation.starts_on
    assert_equal Date.new(2027, 4, 30), variation.finishes_on
    result = CashFlowForecast.new(@project.reload).call
    assert_equal 40_000_00, result.variation_total_cents
    assert_equal({ Date.new(2027, 3, 1) => 20_000_00, Date.new(2027, 4, 1) => 20_000_00 }, result.variation_by_month)
    assert AuditEvent.exists?(auditable_type: "VariationActivity", auditable_id: activity.id, kind: "created",
                              user_id: @admin.id)

    follow_redirect!
    assert_select "li", text: /Glazing/
    assert_select "li", text: /\$40,000\.00/
  end

  test "a second activity adds to the variation's amount and widens its window" do
    sign_in_admin
    add_activity
    add_activity(name: "Doors", amount: "20,000", starts_on: "2027-05-01", finishes_on: "2027-06-30")

    variation = @variation.reload
    assert_equal 60_000_00, variation.amount_cents
    assert_equal Date.new(2027, 3, 1), variation.starts_on
    assert_equal Date.new(2027, 6, 30), variation.finishes_on
    assert_equal 660_000_00, CashFlowForecast.new(@project.reload).call.forecast_total_cents,
                 "the variation's activities raise the forecast total"

    @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", default: true)
    get overview_project_path(@project)
    assert_response :success
    assert_select "[data-cash-flow-dashboard]", text: /Forecast at completion/
    assert_select "[data-cash-flow-dashboard]", text: /\$660,000\.00/
  end

  test "a variation raises the Forecast total on the Summary page while the Baseline stays the plan" do
    sign_in_admin

    get summary_project_path(@project)
    assert_response :success
    assert_select "#summary-tiles p", text: /Baseline cash/
    assert_select "#summary-tiles p", text: /\$600,000\.00/
    assert_select "#summary-tiles p", text: /Forecast cash/
    assert_select "#summary-tiles p", text: /\$685,000\.00/
    assert_select "#summary-tiles p", text: /\+\$85,000\.00/
    assert_select "#summary-totals td", text: /\$685,000\.00/
    assert_equal 685_000_00, CashFlowForecast.new(@project.reload).call.forecast_total_cents

    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_select "#summary-totals td", text: /\$600,000\.00/
  end

  test "an omission variation deducts its activities and keeps its negative sign" do
    sign_in_admin
    credit = add_variation(description: "Omitted joinery", amount_cents: -100_000_00,
                           starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 4, 30))
    add_activity(variation: credit, name: "Joinery omitted", amount: "60,000", starts_on: "2027-03-01",
                 finishes_on: "2027-04-30")

    credit.reload
    assert_equal(-60_000_00, credit.amount_cents)
    assert_equal(-30_000_00, credit.month_series(@project.calendar)[Date.new(2027, 3, 1)])

    get project_variation_path(@project, credit)
    assert_response :success
    assert_select "p", text: /−\$60,000\.00/
    assert_match(/omission/, response.body)

    result = CashFlowForecast.new(@project.reload).call
    # The setup variation (+$85,000) plus this credit (-$60,000).
    assert_equal 25_000_00, result.variation_total_cents
    assert_equal 625_000_00, result.forecast_total_cents
  end

  test "editing and removing the last activity leaves the variation with the last total and its dates" do
    sign_in_admin
    activity = add_activity

    get edit_project_variation_activity_path(@project, @variation, activity)
    assert_response :success
    assert_select "a[aria-label='Back'][data-controller='go-back'][data-action='click->go-back#back'][href=?]",
                  project_variation_path(@project, @variation)
    assert_select "input[name='variation_activity[amount]'][value=?]", "40000.00"

    patch project_variation_activity_path(@project, @variation, activity),
          params: activity_params(name: "Glazing revised", amount: "50,000")
    assert_redirected_to project_variation_path(@project, @variation)
    assert_equal 50_000_00, activity.reload.amount_cents
    assert_equal 50_000_00, @variation.reload.amount_cents

    assert_difference -> { VariationActivity.count }, -1 do
      delete project_variation_activity_path(@project, @variation, activity)
    end
    assert_redirected_to project_variation_path(@project, @variation)
    variation = @variation.reload
    assert_equal 50_000_00, variation.amount_cents
    assert_equal Date.new(2027, 3, 1), variation.starts_on
    assert_equal Date.new(2027, 4, 30), variation.finishes_on
    assert_equal({ Date.new(2027, 3, 1) => 25_000_00, Date.new(2027, 4, 1) => 25_000_00 },
                 variation.month_series(@project.calendar))
  end

  test "removing a variation removes its activities too" do
    sign_in_admin
    add_activity

    assert_difference -> { VariationActivity.count }, -1 do
      delete project_variation_path(@project, @variation)
    end
    assert_redirected_to project_path(@project, open: "variations", anchor: "variations")
    assert_equal 0, VariationActivity.where(project_variation_id: @variation.id).count
  end

  test "an unreadable or negative cost is refused with a readable message" do
    sign_in_admin

    assert_no_difference -> { VariationActivity.count } do
      post project_variation_activities_path(@project, @variation), params: activity_params(amount: "about a lot")
    end
    assert_response :unprocessable_entity
    assert_match(/cost could not be read/, response.body)

    assert_no_difference -> { VariationActivity.count } do
      post project_variation_activities_path(@project, @variation), params: activity_params(amount: "-500")
    end
    assert_response :unprocessable_entity
    assert_match(/cannot be negative/, response.body)
    assert_equal 85_000_00, @variation.reload.amount_cents
  end

  test "while a variation has activities its edit form hides amount and window" do
    sign_in_admin
    add_activity

    get edit_project_variation_path(@project, @variation)
    assert_response :success
    assert_select "input[name='project_variation[amount]']", count: 0
    assert_select "input[name='project_variation[starts_on]']", count: 0
    assert_select "input[name='project_variation[finishes_on]']", count: 0
    assert_match(/come from this variation's activities/, response.body)

    # Posted amount and dates are ignored; description and the PC effect still save.
    patch project_variation_path(@project, @variation), params: { project_variation: {
      description: "Extra facade glazing (revised)", amount: "999,000",
      starts_on: "2027-01-01", finishes_on: "2027-12-31", effect: "extend_pc"
    } }
    assert_redirected_to project_path(@project, open: "variations", anchor: "variations")
    variation = @variation.reload
    assert_equal "Extra facade glazing (revised)", variation.description
    assert_equal "extend_pc", variation.effect
    assert_equal 40_000_00, variation.amount_cents
    assert_equal Date.new(2027, 3, 1), variation.starts_on
    assert_equal Date.new(2027, 4, 30), variation.finishes_on
    assert_equal Date.new(2027, 4, 30), @project.reload.finishes_on,
                 "an Extend PC variation finishing before the project end does not shorten it"
  end

  test "the Summary page lists a variation's activities as rows with their monthly cash" do
    sign_in_admin
    add_activity(name: "Glazing", amount: "40,000")
    add_activity(name: "Doors", amount: "60,000", starts_on: "2027-05-01", finishes_on: "2027-05-31")

    get summary_project_path(@project)
    assert_response :success
    assert_select "td p", text: /Glazing/
    assert_select "td p", text: /Doors/
    assert_select "td p", text: /01 Mar 27 → 30 Apr 27/
    assert_select "td p", text: /01 May 27 → 31 May 27/
    assert_select "a[href=?]", project_variation_path(@project, @variation), text: "Extra facade glazing"
    # Glazing: 20k in Mar, 20k in Apr. Doors: 60k in May. Variation subtotal: 100k.
    assert_select "td", text: /\+\$100,000\.00/
    assert_select "td", text: /\+\$60,000\.00/

    # Same rows and months on Baseline, but with dashes: the baseline stays the plan.
    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_select "td p", text: /Glazing/
    assert_select "td p", text: /Doors/
    assert_select "a[href=?]", project_variation_path(@project, @variation), text: "Extra facade glazing"
    assert_select "td", text: /\+\$100,000\.00/, count: 0
    assert_select "td", text: /\+\$60,000\.00/, count: 0
    assert_select "thead th[data-month='2027-05-01']"
  end

  test "a client sees the variation and its activities read-only" do
    @variation.variation_activities.create!(name: "Glazing", amount_cents: 40_000_00,
                                            starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 4, 30),
                                            spread: "even")
    client = @org.users.create!(username: "var_act_client", email: "var_act_client@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    client.project_memberships.create!(project: @project)
    sign_in_as client

    get project_variation_path(@project, @variation)
    assert_response :success
    assert_select "h1", text: /Extra facade glazing/
    assert_select "li", text: /Glazing/
    assert_select "form[action=?]", project_variation_activities_path(@project, @variation), count: 0
    assert_select "a", text: "Edit variation", count: 0
    assert_select "a", text: "Edit", count: 0
    assert_select "button", text: "Remove", count: 0

    assert_no_difference -> { VariationActivity.count } do
      post project_variation_activities_path(@project, @variation), params: activity_params
    end
    assert_redirected_to project_path(@project)
  end

  test "another organization's variation activity is not reachable" do
    sign_in_admin
    other = organizations(:globex).projects.create!(name: "Globex variations")
    variation = other.project_variations.create!(description: "X", amount_cents: 1_000_00,
                                                 starts_on: Date.new(2027, 1, 1),
                                                 finishes_on: Date.new(2027, 1, 31))

    post project_variation_activities_path(other, variation), params: activity_params
    assert_response :not_found
  end
end
