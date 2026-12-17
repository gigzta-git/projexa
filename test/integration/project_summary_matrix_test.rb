# frozen_string_literal: true

require "test_helper"

# The Summary screen as an HTML version of the workbook: months across the top,
# trades down the side, grouped by discipline with totals, plus a Forecast/Baseline
# switch, variations rows and a pinned trade/total column.
class ProjectSummaryMatrixTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Matrix job #{SecureRandom.hex(3)}", currency: "AUD")
    structure = @project.trade_disciplines.find_by!(code: "structure")
    fit_out = @project.trade_disciplines.find_by!(code: "fit-out")
    @formwork = structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                         finishes_on: Date.new(2027, 4, 30))
    @formwork.set_cost!(amount_cents: 600_000_00) # $150k in each of Jan-Apr 2027
    @joinery = fit_out.trades.create!(name: "Joinery", starts_on: Date.new(2027, 2, 1),
                                      finishes_on: Date.new(2027, 3, 31))
    @joinery.set_cost!(amount_cents: 100_000_00) # $50k in Feb and Mar 2027
  end

  def money(cents)
    Money.new(cents.to_i, @project.money_currency).format
  end

  def cells_for(response, text)
    doc = Nokogiri::HTML(response.body)
    row = doc.css("tbody tr").find { |tr| tr.text.include?(text) }
    assert row, "no row containing #{text.inspect}"
    row.css("td").map { |td| td.text.squish }
  end

  test "the project header links to the Summary matrix and it shows months across, trades down" do
    sign_in_as @admin

    get cash_flow_view_path(@project)
    assert_response :success
    assert_select "a[href=?]", summary_project_cash_flow_path(@project, @project.default_cash_flow), text: "Summary"

    get summary_project_path(@project)
    assert_response :success
    assert_select "h1", text: "Summary"
    # Months across the top, latest first? ascending from result months.
    %w[Jan 27 Feb 27 Mar 27 Apr 27].each do |label|
      assert_select "thead th", text: /#{label}/
    end
    # Trades down the side (sticky) and grouped by discipline.
    assert_select "tbody tr td.sticky a[href=?]", project_trade_path(@project, @formwork), text: "Formwork"
    assert_select "tbody tr td.sticky a[href=?]", project_trade_path(@project, @joinery), text: "Joinery"
    assert_select "tbody td.sticky span", text: "Structure"
    assert_select "tbody td.sticky span", text: "Fit Out"
    # Pinned header/foot total columns exist.
    assert_select "thead th.sticky", minimum: 2
    assert_select "tfoot td.sticky", minimum: 2

    # A trade row's monthly cells: Trade | Total | Jan | Feb | Mar | Apr.
    cells = cells_for(response, "Formwork")
    assert_equal [ "Formwork", "$600,000.00", "$150,000.00", "$150,000.00", "$150,000.00", "$150,000.00" ], cells
    joinery = cells_for(response, "Joinery")
    assert_equal [ "Joinery", "$100,000.00", "—", "$50,000.00", "$50,000.00", "—" ], joinery
    # Stat tiles.
    assert_select "p", text: "Baseline cash"
    assert_select "p", text: "Forecast cash"
    assert_select "p", text: "Change vs baseline"
    assert_select "strong, p", text: /\$700,000\.00/
  end

  test "Forecast applies a delay and shows variations as their own rows; Baseline shows the plan untouched" do
    @project.delays.create!(kind: "weather", starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 5, scope: "project", method: "stretch")
    variation = @project.project_variations.create!(description: "Extra glazing", amount_cents: 85_000_00,
                                                    starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 5, 31),
                                                    effect: "hold_pc")
    result = CashFlowForecast.new(@project.reload).call
    forecast_row = result.rows.find { |row| row.trade.id == @formwork.id }

    sign_in_as @admin
    get summary_project_path(@project)
    assert_response :success
    assert_select "a", text: /Forecast/ # active switch on forecast
    assert_select "tbody td.sticky span", text: "Additions & variations"
    assert_select "tbody tr td.sticky p", text: "Extra glazing"
    assert_select "tbody tr td.sticky p", text: /01 Mar 27 → 31 May 27 · Hold PC Date/

    forecast_cells = cells_for(response, "Formwork")
    # Total column is the row total; May has variation only, so the trade row shows — there.
    assert_equal "$600,000.00", forecast_cells[1]
    assert_equal money(forecast_row.forecast.fetch(Date.new(2027, 2, 1), 0)), forecast_cells[3]
    assert_equal money(forecast_row.forecast.fetch(Date.new(2027, 5, 1), 0)), forecast_cells[6],
                 "the delay's tail lands in May alongside the variation"

    variation_cells = cells_for(response, "Extra glazing")
    assert_equal "+$85,000.00", variation_cells[1]
    assert_equal [ "—", "—", "+$28,333.34", "+$28,333.33", "+$28,333.33" ], variation_cells[2..6]

    # The forecast Total equals the project forecast total.
    assert_select "tfoot td", text: money(result.forecast_total_cents)
    assert_equal 785_000_00, result.forecast_total_cents
    assert_equal 85_000_00, variation.amount_cents

    # Baseline switch: the same layout (months and rows) with baseline numbers; the
    # forecast-only variation rows stay but show dashes.
    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_select "tbody td.sticky span", text: "Additions & variations"
    assert_select "tbody tr td.sticky p", text: "Extra glazing"
    assert_select "thead th[data-month='2027-05-01']"
    variation_cells = cells_for(response, "Extra glazing")
    assert_match(/Extra glazing/, variation_cells[0])
    assert_equal [ "—", "—", "—", "—", "—", "—" ], variation_cells[1..]
    baseline_cells = cells_for(response, "Formwork")
    assert_equal [ "Formwork", "$600,000.00", "$150,000.00", "$150,000.00", "$150,000.00", "$150,000.00", "—" ],
                 baseline_cells
    assert_select "td", text: /\+\$85,000\.00/, count: 0
    assert_select "tfoot td", text: "$700,000.00"
  end

  test "payment certificates add an adjustment row so the rows still reach the forecast total" do
    @project.payment_certificates.create!(
      number: 11, date_issued: Date.new(2027, 3, 10), reference_date: Date.new(2027, 2, 28),
      payment_due_on: Date.new(2027, 3, 21), claimed_cents: 200_000_00, assessed_cents: 200_000_00,
      previously_certified_cents: 100_000_00, assessed_to_date_cents: 300_000_00,
      contract_works_cents: 950_000_00, variations_cents: 0, contract_total_cents: 950_000_00,
      confirmed_at: Time.current
    )
    result = CashFlowForecast.new(@project.reload).call

    sign_in_as @admin
    get summary_project_path(@project)

    assert_response :success
    assert_select "tbody td.sticky span", text: "Payment certificates adjustment"
    assert_select "tfoot td", text: money(result.forecast_total_cents)
  end

  test "members and clients with access can open the summary; unshared projects are not found" do
    member = users(:verified_user)
    member.project_memberships.create!(project: @project)
    sign_in_as member
    get summary_project_path(@project)
    assert_response :success
    assert_select "h1", text: "Summary"

    client = @org.users.create!(username: "matrix_client", email: "matrix_client@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    sign_in_as client
    get summary_project_path(@project)
    assert_response :not_found

    client.project_memberships.create!(project: @project)
    sign_in_as client
    get summary_project_path(@project)
    assert_response :success
  end

  test "an empty project shows a helpful empty state" do
    empty = @org.projects.create!(name: "Empty matrix #{SecureRandom.hex(3)}", currency: "AUD")
    sign_in_as @admin

    get summary_project_path(empty)

    assert_response :success
    assert_match(/No trades yet/, response.body)
  end
end
