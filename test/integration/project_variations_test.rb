# frozen_string_literal: true

require "test_helper"

# Additions & variations on the project page: description, signed cost, window and
# Hold / Extend PC Date. Adds to the forecast, moves the project end only when
# Extending, editable by admins and members, read-only for clients.
class ProjectVariationsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Variations job #{SecureRandom.hex(3)}", currency: "AUD")
    structure = @project.trade_disciplines.find_by!(code: "structure")
    @trade = structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                      finishes_on: Date.new(2027, 4, 30))
    @trade.set_cost!(amount_cents: 600_000_00)
  end

  def add_variation(attributes = {})
    post project_variations_path(@project), params: { project_variation: {
      description: "Extra facade glazing", amount: "85,000",
      starts_on: "2027-03-01", finishes_on: "2027-05-31", effect: "hold_pc"
    }.merge(attributes) }
    @project.project_variations.order(:id).last
  end

  def csv_baseline_forecast
    get cash_flow_project_path(@project, format: :csv)
    assert_response :success
    CSV.parse(response.body, headers: true).map(&:to_h)
  end

  test "the project page has a collapsed Additions & variations card with the form for editors" do
    sign_in_as @admin

    get cash_flow_view_path(@project)

    assert_response :success
    assert_select "section#variations details:not([open])", count: 1
    assert_select "section#variations summary h2", text: /Additions & variations/
    assert_select "section#variations summary", text: /no additions or variations recorded/
    assert_select "form[action=?]", project_variations_path(@project)
    assert_select "input[name='project_variation[description]']"
    assert_select "input[name='project_variation[amount]']"
    assert_select "input[name='project_variation[starts_on]']"
    assert_select "input[name='project_variation[finishes_on]']"
    assert_select "select[name='project_variation[effect]'] option[value=extend_pc]", text: "Extend PC Date"
    assert_select "select[name='project_variation[effect]'] option[value=hold_pc]", text: "Hold PC Date"
    assert_select "select[name='project_variation[effect]'] option[value=extend_pc][selected]"
  end

  test "a member adds an Extend PC Date variation and it adds to the cash flow and extends the end date" do
    member = users(:verified_user)
    member.project_memberships.create!(project: @project)
    ensure_cash_flow(@project).update!(owner: member)
    sign_in_as member
    get cash_flow_view_path(@project)

    variation = add_variation(description: "Extra facade glazing", amount: "85,000",
                              starts_on: "2027-03-01", finishes_on: "2027-05-31", effect: "extend_pc")

    assert_redirected_to cash_flow_view_path(@project, open: "variations", anchor: "variations")
    assert_equal 85_000_00, variation.amount_cents
    assert_equal "extend_pc", variation.effect
    assert_match(/Variation 'Extra facade glazing' added — Extend PC Date/, flash[:notice])
    assert_equal Date.new(2027, 5, 31), @project.reload.finishes_on, "Extend PC Date moves the end date"
    assert_equal 8_500_000, CashFlowForecast.new(@project).call.variation_total_cents

    follow_redirect!
    assert_response :success
    assert_select "section#variations details[open]", count: 1
    assert_select "section#variations", text: /Extra facade glazing/
    assert_select "section#variations", text: /01 Mar 27 → 31 May 27 · Extend PC Date/
    assert_select "section#variations", text: /\+\$85,000\.00/
    assert_select "section#variations summary", text: /1 variation · \+\$85,000\.00 net/

    rows = csv_baseline_forecast
    total = rows.find { |row| row["Month"] == "Total" }
    assert_equal "68500000", total["Forecast"]
    assert_equal "60000000", total["Baseline"], "the baseline stays the imported plan"
    assert_equal "17833334", rows.find { |row| row["Month"] == "2027-03" }["Forecast"]
    assert_equal "2833333", rows.find { |row| row["Month"] == "2027-05" }["Forecast"]
  end

  test "a Hold PC Date variation adds cash without moving the end date" do
    sign_in_as @admin

    add_variation(effect: "hold_pc", finishes_on: "2027-08-31")

    assert_equal Date.new(2027, 4, 30), @project.reload.finishes_on, "Hold PC Date keeps the PC date"
    assert_equal 8_500_000, CashFlowForecast.new(@project).call.forecast_total_cents - 600_000_00
  end

  test "a negative variation deducts from the forecast and reads as a minus" do
    sign_in_as @admin
    get cash_flow_view_path(@project)

    variation = add_variation(description: "Omitted joinery", amount: "-12,000",
                              starts_on: "2027-03-01", finishes_on: "2027-04-30")

    assert_redirected_to cash_flow_view_path(@project, open: "variations", anchor: "variations")
    assert_equal(-12_000_00, variation.amount_cents)
    assert_equal 588_000_00, CashFlowForecast.new(@project.reload).call.forecast_total_cents

    follow_redirect!
    assert_select "section#variations", text: /−\$12,000\.00/
    assert_select "section#variations summary", text: /−\$12,000\.00 net/
  end

  test "an invalid variation is refused with a clear message and nothing is saved" do
    sign_in_as @admin
    assert_no_difference -> { ProjectVariation.count } do
      post project_variations_path(@project), params: { project_variation: {
        description: "", amount: "not a number", starts_on: "2027-03-01", finishes_on: "2027-02-01",
        effect: "hold_pc"
      } }
    end
    assert_redirected_to project_path(@project, open: "variations", anchor: "variations")
    assert_match(/amount could not be read/, flash[:alert])
  end

  test "an admin edits a variation's description, amount, window and effect" do
    sign_in_as @admin
    variation = add_variation

    get edit_project_variation_path(@project, variation)
    assert_response :success
    assert_select "h1", text: "Edit variation"
    assert_select "input[name='project_variation[description]'][value='Extra facade glazing']"
    assert_select "input[name='project_variation[amount]'][value='85000.00']"

    patch project_variation_path(@project, variation), params: { project_variation: {
      description: "Extra facade glazing (revised)", amount: "95,000",
      starts_on: "2027-03-01", finishes_on: "2027-06-30", effect: "extend_pc"
    } }

    assert_redirected_to project_path(@project, open: "variations", anchor: "variations")
    variation.reload
    assert_equal "Extra facade glazing (revised)", variation.description
    assert_equal 95_000_00, variation.amount_cents
    assert_equal "extend_pc", variation.effect
    assert_equal Date.new(2027, 6, 30), @project.reload.finishes_on
    assert_match(/updated/, flash[:notice])
  end

  test "an invalid edit re-renders the form with errors and leaves the variation alone" do
    sign_in_as @admin
    variation = add_variation

    patch project_variation_path(@project, variation), params: { project_variation: {
      description: "Changed", amount: "nope", starts_on: "2027-03-01", finishes_on: "2027-05-31", effect: "hold_pc"
    } }

    assert_response :unprocessable_entity
    assert_select "li", text: /amount could not be read/
    variation.reload
    assert_equal "Extra facade glazing", variation.description
    assert_equal 85_000_00, variation.amount_cents
  end

  test "removing a variation takes it out of the forecast" do
    sign_in_as @admin
    variation = add_variation

    assert_difference -> { ProjectVariation.count }, -1 do
      delete project_variation_path(@project, variation)
    end
    assert_redirected_to project_path(@project, open: "variations", anchor: "variations")
    assert_equal 600_000_00, CashFlowForecast.new(@project.reload).call.forecast_total_cents
    assert_equal Date.new(2027, 4, 30), @project.reload.finishes_on
  end

  test "a client sees the variations list read-only and cannot change it" do
    sign_in_as @admin
    variation = add_variation
    client = @org.users.create!(username: "variation_client", email: "variation_client@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    client.project_memberships.create!(project: @project)
    ensure_cash_flow(@project).cash_flow_shares.create!(user: client)
    sign_in_as client

    get cash_flow_view_path(@project)
    assert_response :success
    assert_select "section#variations", text: /Extra facade glazing/
    assert_select "section#variations form[action=?]", project_variations_path(@project), count: 0
    assert_select "section#variations a[href=?]", edit_project_variation_path(@project, variation), count: 0
    assert_select "section#variations button", text: "Remove", count: 0

    assert_no_difference -> { ProjectVariation.count } do
      post project_variations_path(@project), params: { project_variation: {
        description: "Client addition", amount: "1,000", starts_on: "2027-03-01",
        finishes_on: "2027-03-31", effect: "hold_pc"
      } }
    end
    assert_redirected_to project_path(@project)
    assert_match(/read-only/, flash[:alert])

    get edit_project_variation_path(@project, variation)
    assert_redirected_to project_path(@project)
    patch project_variation_path(@project, variation), params: { project_variation: { description: "Client edit" } }
    assert_redirected_to project_path(@project)
    delete project_variation_path(@project, variation)
    assert_redirected_to project_path(@project)
    assert_equal "Extra facade glazing", variation.reload.description
  end

  test "a variation project not shared with a client is not found" do
    sign_in_as @admin
    variation = add_variation
    client = @org.users.create!(username: "outside_client", email: "outside_client@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    sign_in_as client

    get edit_project_variation_path(@project, variation)
    assert_response :not_found
    post project_variations_path(@project), params: { project_variation: { description: "x", amount: "1" } }
    assert_response :not_found
  end
end
