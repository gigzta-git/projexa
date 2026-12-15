# frozen_string_literal: true

require "test_helper"

# Inline month editing on the Summary grid: click a Baseline trade cell, save one
# month through Turbo Stream, and the whole grid (row totals, subtotals, tiles) updates.
class SummaryInlineEditTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Inline edit #{SecureRandom.hex(3)}", currency: "AUD")
    structure = @project.trade_disciplines.find_by!(code: "structure")
    @formwork = structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                         finishes_on: Date.new(2027, 4, 30))
    @formwork.set_cost!(amount_cents: 600_000_00) # 150k Jan-Apr
  end

  def monthly(trade = @formwork)
    trade.trade_costs.joins(:project_period).order("project_periods.starts_on")
          .pluck("project_periods.starts_on", :amount_cents).to_h
  end

  test "the Baseline grid offers click-to-edit cells for editors only; Forecast shows none" do
    sign_in_as @admin

    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_no_match(/summary-cell-edited/, response.body)
    assert_select "[data-controller='inline-cell']", count: 4
    assert_select "form[action=?]", adjust_month_project_trade_path(@project, @formwork), count: 4
    assert_select "input[name='month'][value=?]", "2027-02-01"
    assert_select "button[title='Click to edit Feb 2027']"

    get summary_project_path(@project)
    assert_response :success
    assert_select "[data-controller='inline-cell']", count: 0
    assert_match(/edit values on Baseline/, response.body)
  end

  test "saving one Baseline cell through the Turbo Stream updates the month, row total, tile and forecast" do
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "140,000" }

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    # Targeted streams: tiles, this trade's row, its discipline row and the totals —
    # not the whole grid (so scroll and focus are not thrown away).
    assert_includes response.body, '<turbo-stream action="replace" target="summary-tiles">'
    assert_includes response.body, '<turbo-stream action="replace" target="summary-trade-'
    assert_includes response.body, '<turbo-stream action="replace" target="summary-discipline-'
    assert_includes response.body, '<turbo-stream action="replace" target="summary-totals">'
    assert_no_match(/target="summary-content"/, response.body)
    assert_includes response.body, "$140,000.00"
    assert_includes response.body, "$590,000.00"
    assert_equal 1, response.body.scan(/summary-cell-edited/).size, "only the edited cell is highlighted"
    assert_includes response.body, "summary-cell-edited"
    assert_equal({ Date.new(2027, 1, 1) => 150_000_00, Date.new(2027, 2, 1) => 140_000_00,
                   Date.new(2027, 3, 1) => 150_000_00, Date.new(2027, 4, 1) => 150_000_00 }, monthly)
    assert_equal 590_000_00, @formwork.reload.total_cents
    assert_equal 590_000_00, CashFlowForecast.new(@project.reload).call.forecast_total_cents
    assert AuditEvent.exists?(auditable_type: "Trade", auditable_id: @formwork.id, kind: "updated",
                              user_id: @admin.id)
  end

  test "editing a cell above the trade's total flags it red as over budget until it is back within budget" do
    sign_in_as @admin
    assert_equal 600_000_00, @formwork.budget_cents

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "200,000", refocus: "1" }

    assert_response :success
    assert_includes response.body, "summary-cell-over-budget"
    assert_includes response.body, "summary-trade-over-budget"
    assert_includes response.body, "over by $50,000.00"
    assert_includes response.body, "Over budget by $50,000.00"
    assert_equal 1, response.body.scan(/summary-cell-over-budget/).size,
                 "only the edited month cell turns red"
    assert_equal 650_000_00, @formwork.reload.total_cents
    assert_equal 600_000_00, @formwork.budget_cents, "the budget is not changed by the edit"

    # A reload keeps the trade Total red while it is over; no month is marked edited.
    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_select "td#summary-trade-total-#{@formwork.id}.summary-trade-over-budget", text: /over by \$50,000\.00/
    assert_no_match(/summary-cell-over-budget/, response.body)

    # Bringing the sum back within budget clears the red highlight.
    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "150,000", refocus: "1" }
    assert_response :success
    assert_no_match(/summary-trade-over-budget/, response.body)
    assert_no_match(/summary-cell-over-budget/, response.body)
    assert_no_match(/over by/, response.body)
    assert_not @formwork.reload.over_budget?
  end

  test "clearing a cell to zero removes that month's cost" do
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-03-01", amount: "" }

    assert_response :success
    assert_nil monthly[Date.new(2027, 3, 1)]
    assert_equal 450_000_00, @formwork.reload.total_cents
    assert_includes response.body, "$450,000.00"
  end

  test "a plain HTML submit redirects back to the Baseline grid" do
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, @formwork),
          params: { month: "2027-02-01", amount: "140,000" }

    assert_redirected_to summary_project_path(@project, side: "baseline")
    assert_equal 140_000_00, monthly[Date.new(2027, 2, 1)]
  end

  test "editing a lump trade's cell converts its lump to monthly rows" do
    insurance = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Insurance", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 4, 30)
    )
    insurance.set_cost!(amount_cents: 45_000_00, spread: "on_date", occurs_on: Date.new(2027, 3, 15))
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, insurance, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "10,000" }

    assert_response :success
    insurance.reload
    assert_equal 55_000_00, insurance.total_cents
    assert_equal({ Date.new(2027, 2, 1) => 10_000_00, Date.new(2027, 3, 1) => 45_000_00 }, monthly(insurance))
    assert_includes response.body, "$55,000.00"
  end

  test "an unreadable amount is refused and nothing changes" do
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, @formwork),
          params: { month: "2027-02-01", amount: "not a number" }

    assert_redirected_to summary_project_path(@project, side: "baseline")
    assert_match(/amount could not be read/, flash[:alert])
    assert_equal 150_000_00, monthly[Date.new(2027, 2, 1)]
    assert_equal 600_000_00, @formwork.reload.total_cents
  end

  test "a member can edit a cell; a client cannot (no controls, and the write is refused)" do
    member = users(:verified_user)
    member.project_memberships.create!(project: @project)
    sign_in_as member

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "140,000" }
    assert_response :success
    assert_equal 140_000_00, monthly[Date.new(2027, 2, 1)]

    client = @org.users.create!(username: "edit_client", email: "edit_client@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    client.project_memberships.create!(project: @project)
    sign_in_as client

    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_select "[data-controller='inline-cell']", count: 0
    assert_select "form[action=?]", adjust_month_project_trade_path(@project, @formwork), count: 0

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "1" }
    assert_redirected_to project_path(@project)
    assert_match(/read-only/, flash[:alert])
    assert_equal 140_000_00, monthly[Date.new(2027, 2, 1)]
  end
  test "an over-budget trade's Total cell is red in the Forecast view too, with no month cell marked" do
    sign_in_as @admin
    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "200,000" }
    assert_response :success

    get summary_project_path(@project)
    assert_response :success
    assert_select "td#summary-trade-total-#{@formwork.id}.summary-trade-over-budget", text: /over by \$50,000\.00/
    assert_no_match(/summary-cell-over-budget/, response.body)
  end

  test "a date-only edit trade re-spread keeps an over-budget trade's budget, while entering an amount resets it" do
    sign_in_as @admin
    # Push Formwork over budget with a monthly edit: 650k against a 600k budget.
    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "200,000" }
    assert @formwork.reload.over_budget?

    discipline = @formwork.trade_discipline
    # Moving the dates re-spreads the same total; the budget stays 600k and it is still over.
    patch project_trade_path(@project, @formwork), params: {
      trade: { trade_discipline_id: discipline.id, name: "Formwork",
               starts_on: "2027-01-04", finishes_on: "2027-05-31", spread: "even" }
    }
    assert_redirected_to project_path(@project)
    formwork = @formwork.reload
    assert_equal 650_000_00, formwork.total_cents
    assert_equal 600_000_00, formwork.budget_cents, "a date-only re-spread does not reset the budget"
    assert formwork.over_budget?

    # Entering a new amount replaces the money and resets the budget to it.
    patch project_trade_path(@project, formwork), params: {
      trade: { trade_discipline_id: discipline.id, name: "Formwork",
               starts_on: "2027-01-04", finishes_on: "2027-05-31", amount: "650,000", spread: "even" }
    }
    assert_redirected_to project_path(@project)
    formwork.reload
    assert_equal 650_000_00, formwork.total_cents
    assert_equal 650_000_00, formwork.budget_cents, "replacing the amount resets the budget"
    assert_not formwork.over_budget?
  end
end
