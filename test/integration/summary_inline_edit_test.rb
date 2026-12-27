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

  test "both Summary grids offer click-to-edit cells for editors" do
    sign_in_as @admin

    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_no_match(/summary-cell-edited/, response.body)
    assert_select "[data-controller='inline-cell']", count: 4
    assert_select "form[action=?]", adjust_month_project_trade_path(@project, @formwork), count: 4
    assert_select "input[name='month'][value=?]", "2027-02-01"
    assert_select "input[name='side'][value='baseline']", count: 4
    assert_select "button[title='Click to edit Feb 2027']"

    get summary_project_path(@project)
    assert_response :success
    assert_select "[data-controller='inline-cell']", count: 4
    assert_select "input[name='side'][value='forecast']", count: 4
    assert_match(/click any trade cell to edit the plan — the forecast recalculates/, response.body)
  end

  test "a Forecast cell edit updates the plan and returns the Forecast grid" do
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "140,000", side: "forecast" }

    assert_response :success
    assert_includes response.body, "$140,000.00"
    assert_equal 600_000_00, @formwork.reload.total_cents
    assert_equal({ Date.new(2027, 1, 1) => 153_333_34, Date.new(2027, 2, 1) => 140_000_00,
                   Date.new(2027, 3, 1) => 153_333_33, Date.new(2027, 4, 1) => 153_333_33 }, monthly)

    patch adjust_month_project_trade_path(@project, @formwork),
          params: { month: "2027-02-01", amount: "150,000", side: "forecast" }
    assert_redirected_to summary_project_path(@project)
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
    assert_includes response.body, "$600,000.00"
    assert_equal 1, response.body.scan(/summary-cell-edited/).size, "only the edited cell is highlighted"
    assert_includes response.body, "summary-cell-edited"
    assert_equal({ Date.new(2027, 1, 1) => 153_333_34, Date.new(2027, 2, 1) => 140_000_00,
                   Date.new(2027, 3, 1) => 153_333_33, Date.new(2027, 4, 1) => 153_333_33 }, monthly)
    assert_equal 600_000_00, @formwork.reload.total_cents
    assert_equal 600_000_00, CashFlowForecast.new(@project.reload).call.forecast_total_cents
    assert AuditEvent.exists?(auditable_type: "Trade", auditable_id: @formwork.id, kind: "updated",
                              user_id: @admin.id)
  end

  test "increasing an amount uses headroom and reduces other months proportionally within the trade total" do
    sign_in_as @admin
    assert_equal 600_000_00, @formwork.budget_cents

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "210,000", refocus: "1" }

    assert_response :success
    assert_equal({ Date.new(2027, 1, 1) => 130_000_00, Date.new(2027, 2, 1) => 210_000_00,
                   Date.new(2027, 3, 1) => 130_000_00, Date.new(2027, 4, 1) => 130_000_00 }, monthly)
    assert_equal 600_000_00, @formwork.reload.total_cents
    assert_equal 600_000_00, @formwork.budget_cents
    assert_not @formwork.over_budget?
    assert_no_match(/summary-trade-over-budget/, response.body)
    assert_includes response.body, "$210,000.00"
  end

  test "increasing an amount on the Forecast side balances within the trade total too" do
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "210,000", side: "forecast" }

    assert_response :success
    assert_equal 600_000_00, @formwork.reload.total_cents
    assert_not @formwork.over_budget?
    assert_no_match(/summary-trade-over-budget/, response.body)
    assert_includes response.body, "$210,000.00"
    assert_includes response.body, "$130,000.00"
  end

  test "an amount above the trade's total is refused and nothing changes" do
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, @formwork),
          params: { month: "2027-02-01", amount: "700,000" }
    assert_redirected_to summary_project_path(@project, side: "baseline")
    assert_match(/over its total of \$600,000\.00/, flash[:alert])
    assert_equal 150_000_00, monthly[Date.new(2027, 2, 1)]
    assert_equal 600_000_00, @formwork.reload.total_cents
  end

  test "the Summary can be toggled to percentages of the remaining uncertified forecast" do
    second = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Prelims", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 31)
    )
    second.set_cost!(amount_cents: 100_000_00)
    sign_in_as @admin

    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_select "a", text: "Amounts"
    assert_select "a[href=?]", summary_project_path(@project, side: "baseline", cells: "percent"),
                  text: "Percentage"

    get summary_project_path(@project, side: "baseline", cells: "percent")
    assert_response :success
    # Each trade's remaining uncertified cells are percentages of that trade's own
    # remainder: Formwork Jan = 150k/600k = 25%, Prelims = 100%; trade total 100%.
    assert_select "#summary-cell-#{@formwork.id}-2027-01-01", text: /25%/
    assert_select "#summary-trade-total-#{@formwork.id}", text: /100%/
    assert_select "#summary-cell-#{second.id}-2027-01-01", text: /100%/
    assert_select "#summary-trade-total-#{second.id}", text: /100%/
    # Subtotals and footer are shares of the project total (700k): Jan = 250k = 35.7%.
    assert_select "#summary-totals td", text: /35\.7%/
    assert_select "#summary-totals td", text: /100%/
    # Cells stay editable in percentage mode; the input shows the percentage.
    assert_select "[data-controller='inline-cell']", minimum: 1
    assert_select "form[action=?]", adjust_month_project_trade_path(@project, @formwork), count: 4
    assert_select "input[name='mode'][value='percent']", minimum: 1
    assert_select "input[aria-label='Formwork Jan 2027 percentage'][value='25']"
    assert_match(/click any trade cell to edit that month's percentage/, response.body)
    assert_select "a[href=?]", summary_project_path(@project, side: "baseline", cells: "amount"), text: "Amounts"
    # Side switches preserve the percentage view.
    assert_select "a[href=?]", summary_project_path(@project, cells: "percent"), text: "Forecast"

    # The percentage choice is remembered for the session until Amounts is chosen.
    get summary_project_path(@project)
    assert_response :success
    assert_select "#summary-cell-#{@formwork.id}-2027-01-01", text: /25%/
    assert_select "input[name='mode'][value='percent']", minimum: 1

    get summary_project_path(@project, cells: "amount")
    assert_response :success
    assert_select "[data-controller='inline-cell']", count: 8
    get summary_project_path(@project)
    assert_select "[data-controller='inline-cell']", count: 8
  end

  test "editing a percentage cell converts the percentage of the trade remainder to dollars" do
    second = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Prelims", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 31)
    )
    second.set_cost!(amount_cents: 100_000_00)
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "20", mode: "percent", side: "baseline" }

    assert_response :success
    # 20% of Formwork's 600k remainder = 120k; the trade total stays 600k, so the
    # cell redraws at 20% and remains in percentage mode with a percentage input.
    assert_equal 120_000_00, monthly[Date.new(2027, 2, 1)]
    assert_equal 600_000_00, @formwork.reload.total_cents
    assert_includes response.body, "20%"
    assert_select "input[name='mode'][value='percent']", minimum: 1
    assert_includes response.body, "Formwork Feb 2027 percentage"
  end

  test "reducing one percentage shares the freed amount across the other months and keeps the trade total" do
    second = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Prelims", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 31)
    )
    second.set_cost!(amount_cents: 100_000_00)
    sign_in_as @admin

    get summary_project_path(@project, side: "baseline", cells: "percent")
    assert_response :success
    assert_select "#summary-cell-#{@formwork.id}-2027-01-01", text: /25%/
    assert_select "#summary-trade-total-#{@formwork.id}", text: /100%/
    assert_select "#summary-cell-#{second.id}-2027-01-01", text: /100%/
    assert_select "#summary-totals td", text: /35\.7%/

    # Reduce Formwork's February cell from 25% to 20% of its 600k remainder:
    # 20% of 600k = 120k (down from 150k). The freed 30k is shared across the
    # other Formwork months (10k each), keeping Formwork at 600k.
    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "20", mode: "percent", side: "baseline" }
    assert_response :success

    assert_equal 120_000_00, monthly[Date.new(2027, 2, 1)]
    assert_equal 160_000_00, monthly[Date.new(2027, 1, 1)]
    assert_equal 160_000_00, monthly[Date.new(2027, 3, 1)]
    assert_equal 160_000_00, monthly[Date.new(2027, 4, 1)]
    assert_equal 600_000_00, @formwork.reload.total_cents
    assert_equal 100_000_00, second.reload.total_cents, "other trades stay unchanged"

    assert_select "#summary-cell-#{@formwork.id}-2027-01-01", text: /26\.7%/
    assert_select "#summary-cell-#{@formwork.id}-2027-02-01", text: /20%/
    assert_select "#summary-cell-#{second.id}-2027-01-01", text: /100%/
    assert_select "#summary-trade-total-#{@formwork.id}", text: /100%/
    assert_select "#summary-totals td", text: /37\.1%/
    assert_select "#summary-totals td", text: /100%/
  end

  test "increasing a percentage uses headroom and reduces other months proportionally within the trade total" do
    second = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Prelims", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 31)
    )
    second.set_cost!(amount_cents: 100_000_00)
    sign_in_as @admin

    # Formwork is 600k over 4 months. 30% of its 600k remainder = 180k for Feb
    # (up from 150k). The 30k excess reduces Jan/Mar/Apr proportionally (equal
    # weights here) to 140k each, keeping Formwork at its 600k total.
    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "30", mode: "percent", side: "baseline" }
    assert_response :success

    assert_equal({ Date.new(2027, 1, 1) => 140_000_00, Date.new(2027, 2, 1) => 180_000_00,
                   Date.new(2027, 3, 1) => 140_000_00, Date.new(2027, 4, 1) => 140_000_00 }, monthly)
    assert_equal 600_000_00, @formwork.reload.total_cents
    assert_not @formwork.over_budget?
    assert_equal 100_000_00, second.reload.total_cents

    assert_select "#summary-cell-#{@formwork.id}-2027-02-01", text: /30%/
    assert_select "#summary-cell-#{@formwork.id}-2027-01-01", text: /23\.3%/
    assert_select "#summary-trade-total-#{@formwork.id}", text: /100%/
    assert_select "#summary-cell-#{second.id}-2027-01-01", text: /100%/
    assert_select "#summary-totals td", text: /100%/
  end

  test "a percentage above 100 is refused and nothing changes" do
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "101", mode: "percent", side: "baseline" }
    assert_redirected_to summary_project_path(@project, side: "baseline", cells: "percent")
    assert_match(/percentage could not be read/, flash[:alert])
    assert_equal 150_000_00, monthly[Date.new(2027, 2, 1)]
    assert_equal 600_000_00, @formwork.reload.total_cents
  end

  test "a percentage cell accepts a percent sign and rejects unreadable values" do
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "20%", mode: "percent", side: "baseline" }
    assert_response :success
    assert_equal 120_000_00, monthly[Date.new(2027, 2, 1)]
    after_valid_edit = monthly

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-03-01", amount: "not a percentage", mode: "percent", side: "baseline" }
    assert_redirected_to summary_project_path(@project, side: "baseline", cells: "percent")
    assert_match(/percentage could not be read/, flash[:alert])
    assert_equal after_valid_edit, monthly

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-03-01", amount: "150", mode: "percent", side: "baseline" }
    assert_redirected_to summary_project_path(@project, side: "baseline", cells: "percent")
    assert_match(/percentage could not be read/, flash[:alert])
    assert_equal after_valid_edit, monthly
  end

  test "a client can edit percentage cells but not amount cells" do
    client = @org.users.create!(username: "summary_client", email: "summary_client@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    client.project_memberships.create!(project: @project)
    sign_in_as client

    get summary_project_path(@project, side: "baseline", cells: "percent")
    assert_response :success
    assert_select "input[name='mode'][value='percent']", minimum: 1

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "20", mode: "percent", side: "baseline" }
    assert_response :success
    assert_equal 120_000_00, monthly[Date.new(2027, 2, 1)]
    after_edit = monthly

    get summary_project_path(@project, side: "baseline", cells: "amount")
    assert_response :success
    assert_select "[data-controller='inline-cell']", count: 0

    patch adjust_month_project_trade_path(@project, @formwork),
          params: { month: "2027-03-01", amount: "100000", side: "baseline" }
    assert_redirected_to project_path(@project)
    assert_equal after_edit, monthly
  end

  test "clearing a cell to zero removes that month but shares its budget across the other months" do
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-03-01", amount: "" }

    assert_response :success
    assert_nil monthly[Date.new(2027, 3, 1)]
    assert_equal 600_000_00, @formwork.reload.total_cents
    assert_equal 200_000_00, monthly[Date.new(2027, 1, 1)]
    assert_equal 200_000_00, monthly[Date.new(2027, 2, 1)]
    assert_equal 200_000_00, monthly[Date.new(2027, 4, 1)]
    assert_includes response.body, "$600,000.00"
  end

  test "past months are locked for non-admins and editable by admins" do
    @project = @org.projects.create!(name: "Past lock #{SecureRandom.hex(3)}", currency: "AUD")
    structure = @project.trade_disciplines.find_by!(code: "structure")
    starts = Date.current.prev_month(2).beginning_of_month
    finishes = Date.current.next_month.end_of_month
    trade = structure.trades.create!(name: "Legacy trade", starts_on: starts, finishes_on: finishes)
    trade.set_cost!(amount_cents: 400_000_00)
    member = users(:verified_user)
    member.project_memberships.create!(project: @project)
    sign_in_as member

    get summary_project_path(@project, side: "baseline")
    assert_response :success

    past_months = [ Date.current.prev_month(2).beginning_of_month, Date.current.prev_month.beginning_of_month ]
    editable_months = [ Date.current.beginning_of_month, Date.current.next_month.beginning_of_month ]

    past_months.each do |month|
      header = css_select("thead th[title^='Past month']").find { |th| th.text.include?(month.strftime("%b %y")) }
      assert header, "past month #{month.strftime('%b %Y')} header should be marked as locked"
      assert_includes header["class"], "summary-month-past"
      assert header.at_css("svg"), "past month header carries a lock icon for non-admins"

      cell = css_select("#summary-cell-#{trade.id}-#{month.iso8601}").first
      assert cell, "cell for #{month.strftime('%b %Y')} should be rendered"
      assert_includes cell["class"], "summary-cell-past"
      assert_equal "Past month — locked", cell["title"]
      assert_nil cell.at_css("[data-controller='inline-cell']"), "past month must not offer inline editing to non-admins"
      assert_nil cell.at_css("form"), "past month has no inline edit form for non-admins"
    end

    current_header = css_select("thead th[data-current-month]").first
    assert current_header, "the current calendar month header is marked for scrolling"
    assert_equal Date.current.beginning_of_month.iso8601, current_header["data-month"]
    assert_not_includes current_header["class"], "summary-month-past"
    assert_includes current_header["class"], "summary-month-current"
    assert_equal "Current month (#{Date.current.strftime('%B %Y')})", current_header["title"]

    current_cell = css_select("#summary-cell-#{trade.id}-#{Date.current.beginning_of_month.iso8601}").first
    assert_includes current_cell["class"], "summary-cell-current"
    assert_not_includes current_cell["class"], "summary-cell-past"
    future_cell = css_select("#summary-cell-#{trade.id}-#{Date.current.next_month.beginning_of_month.iso8601}").first
    assert_not_includes future_cell["class"], "summary-cell-current"

    editable_months.each do |month|
      cell = css_select("#summary-cell-#{trade.id}-#{month.iso8601}").first
      assert_not_includes cell["class"], "summary-cell-past"
      assert cell.at_css("[data-controller='inline-cell']"), "current/future month stays editable"
      form = cell.at_css("form")
      assert form, "current/future month has its inline edit form"
      assert_match(adjust_month_project_trade_path(@project, trade), form["action"])
    end

    before = trade.reload.total_cents
    current_month = editable_months.first
    past_month = past_months.last
    patch adjust_month_project_trade_path(@project, trade),
          params: { month: past_month.iso8601, amount: "10,000" }
    assert_redirected_to summary_project_path(@project, side: "baseline")
    assert_match(/Past months are locked/, flash[:alert])
    assert_equal before, trade.reload.total_cents, "a non-admin cannot change a past month directly"

    patch adjust_month_project_trade_path(@project, trade),
          params: { month: current_month.iso8601, amount: "50,000" }
    assert_redirected_to summary_project_path(@project, side: "baseline")
    current_after = trade.trade_costs.joins(:project_period)
                            .where(project_periods: { starts_on: current_month }).sum(:amount_cents)
    assert_equal 50_000_00, current_after, "the current month stays editable"
    assert_equal before, trade.reload.total_cents, "balancing keeps the trade total"

    # The Forecast side is read-only everywhere, and its past months are shaded too.
    get summary_project_path(@project)
    assert_response :success
    past_cell = css_select("#summary-cell-#{trade.id}-#{past_months.last.iso8601}").first
    assert_includes past_cell["class"], "summary-cell-past"
    assert_equal "Past month — locked", past_cell["title"]
    assert_select "thead th.summary-month-past svg", minimum: 1
    assert_select "thead th[data-current-month]", count: 1
    assert_select "[data-controller='summary-scroll']", count: 1
    assert_match(/past months are shaded green/, response.body)
    current_cell = css_select("#summary-cell-#{trade.id}-#{Date.current.beginning_of_month.iso8601}").first
    assert_not_includes current_cell["class"], "summary-cell-past"

    # Admins can edit past months in Amounts view.
    sign_in_as @admin
    get summary_project_path(@project, side: "baseline")
    assert_response :success
    admin_past_cell = css_select("#summary-cell-#{trade.id}-#{past_month.iso8601}").first
    assert_includes admin_past_cell["class"], "summary-cell-past-editable"
    assert admin_past_cell.at_css("[data-controller='inline-cell']"), "admin can edit the past month"
    assert_nil css_select("thead th[title^='Past month']").find { |th| th["title"].include?("locked") && th.text.include?(past_month.strftime("%b %y")) },
               "admin past header is not marked locked"
    patch adjust_month_project_trade_path(@project, trade),
          params: { month: past_month.iso8601, amount: "10,000" }
    assert_redirected_to summary_project_path(@project, side: "baseline")
    past_after = trade.trade_costs.joins(:project_period)
                       .where(project_periods: { starts_on: past_month }).sum(:amount_cents)
    assert_equal 10_000_00, past_after, "an admin can change a past month"
    assert_equal before, trade.reload.total_cents, "balancing keeps the trade total"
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
    assert_equal 45_000_00, insurance.total_cents
    assert_equal({ Date.new(2027, 2, 1) => 10_000_00, Date.new(2027, 3, 1) => 35_000_00 }, monthly(insurance))
    assert_includes response.body, "$45,000.00"
  end

  test "an unreadable amount is refused and nothing changes" do
    sign_in_as @admin

    patch adjust_month_project_trade_path(@project, @formwork),
          params: { month: "2027-02-01", amount: "not a number" }

    assert_redirected_to summary_project_path(@project, side: "baseline")
    assert_match(/amount could not be read/, flash[:alert])
    assert_equal 150_000_00, monthly[Date.new(2027, 2, 1)]
    assert_equal 600_000_00, @formwork.reload.total_cents

    patch adjust_month_project_trade_path(@project, @formwork),
          params: { month: "2027-02-01", amount: "12abc" }
    assert_redirected_to summary_project_path(@project, side: "baseline")
    assert_match(/amount could not be read/, flash[:alert])
    assert_equal 150_000_00, monthly[Date.new(2027, 2, 1)]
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

    get summary_project_path(@project)
    assert_response :success
    assert_select "[data-controller='inline-cell']", count: 0

    patch adjust_month_project_trade_path(@project, @formwork, format: :turbo_stream),
          params: { month: "2027-02-01", amount: "1" }
    assert_redirected_to project_path(@project)
    assert_match(/read-only/, flash[:alert])
    assert_equal 140_000_00, monthly[Date.new(2027, 2, 1)]
  end
  test "an over-budget trade's Total cell is red in the Forecast view too, with no month cell marked" do
    sign_in_as @admin
    @formwork.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 200_000_00)

    get summary_project_path(@project)
    assert_response :success
    assert_select "td#summary-trade-total-#{@formwork.id}.summary-trade-over-budget", text: /over by \$50,000\.00/
    assert_no_match(/summary-cell-over-budget/, response.body)
  end

  test "a date-only edit trade re-spread keeps an over-budget trade's budget, while entering an amount resets it" do
    sign_in_as @admin
    # Push Formwork over budget with a direct monthly edit: 650k against a 600k budget.
    @formwork.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 200_000_00)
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
  test "the summary grid has zoom and fit controls" do
    sign_in_as @admin
    get summary_project_path(@project)
    assert_response :success
    assert_select "[data-controller='summary-zoom'] [role='group'][aria-label='Summary zoom']"
    assert_select "button[aria-label='Zoom out']"
    assert_select "button[aria-label='Zoom in']"
    assert_select "button", text: "Fit"
  end
end
