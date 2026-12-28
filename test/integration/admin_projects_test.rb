# frozen_string_literal: true

require "test_helper"

# The project screens: the trade structure, the money, and the forecast scenarios.
class AdminProjectsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    sign_in_as @admin
  end

  def create_project(name: "Kyabra")
    post projects_path, params: { project: { name: name, currency: "AUD", working_days: %w[1 2 3 4 5] } }
    Project.find_by!(name: name)
  end

  def add_trade(project, discipline:, name: "Formwork", starts_on: Date.new(2027, 1, 4),
                finishes_on: Date.new(2027, 6, 30), amount: "600,000", spread: "monthly",
                occurs_on: nil)
    post project_trades_path(project), params: {
      trade: { trade_discipline_id: discipline.id, name: name, starts_on: starts_on, finishes_on: finishes_on,
               amount: amount, spread: spread, occurs_on: occurs_on }
    }
    project.trades.find_by(name: name)
  end

  test "a new project starts with the standard trade disciplines" do
    project = create_project

    names = project.trade_disciplines.ordered.map(&:name)
    assert_equal Project::STANDARD_DISCIPLINES.map { |(_, name, _)| name }, names
    assert_redirected_to project_path(project)
  end

  test "the project list and page render" do
    project = create_project
    create_project(name: "Second job")

    get projects_path
    assert_response :success
    assert_select ".project-name", text: /Kyabra/

    get project_path(project)
    assert_redirected_to new_project_cash_flow_path(project)
    follow_redirect!
    assert_response :success
    assert_select "h1", text: "Create your first cash flow"

    get cash_flow_view_path(project)
    assert_response :success
    assert_select "a[href=?]", project_trade_disciplines_path(project), text: /Trade disciplines/
  end

  test "the projects list always renders even when there is only one project" do
    project = create_project

    get projects_path

    assert_response :success
    assert_select ".project-name", text: project.name
    assert_select "button[aria-controls=?]", "project-cash-flows-#{project.id}"
  end

  test "a member with one shared project sees the projects list and can start a new cash flow" do
    project = create_project
    project.project_memberships.create!(user: users(:verified_user))
    sign_in_as users(:verified_user)

    get projects_path

    assert_response :success
    assert_select ".project-name", text: project.name
    assert_select "#project-cash-flows-#{project.id} a[href=?]", new_project_cash_flow_path(project),
                  text: "Create your first cash flow"
    assert_select "#project-cash-flows-#{project.id} a[href=?]", edit_project_path(project), count: 0

    get new_project_cash_flow_path(project)
    assert_response :success

    assert_difference -> { project.cash_flows.count }, 1 do
      post project_cash_flows_path(project), params: { cash_flow: { name: "Member flow", forecast_stance: "balanced" } }
    end
    flow = project.cash_flows.find_by!(name: "Member flow")
    assert flow.default?
    assert_redirected_to setup_project_cash_flow_path(project, flow, step: "workbook")
  end

  test "adding a trade spreads its total across the months it spans" do
    project = create_project
    discipline = project.trade_disciplines.find_by(code: "structure")

    trade = add_trade(project, discipline: discipline)

    assert trade.present?
    assert_equal "client", trade.origin
    assert_equal 600_000_00, trade.total_cents
    # Jan–Jun 2027 inclusive.
    assert_equal 6, trade.trade_costs.count
    assert_equal 100_000_00, trade.trade_costs.monthly.sum(:amount_cents) / 6
    assert_equal Date.new(2027, 1, 1), project.project_periods.minimum(:starts_on)
  end

  test "adding a trade on an S-curve spreads its money unevenly and keeps the total" do
    project = create_project
    discipline = project.trade_disciplines.find_by(code: "structure")

    trade = add_trade(project, discipline: discipline, name: "Curved", amount: "600,000",
                      starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 12, 31), spread: "s_curve")

    assert_equal 600_000_00, trade.total_cents
    assert_equal "s_curve", trade.reload.spread
    amounts = trade.trade_costs.order(:id).map(&:amount_cents)
    assert_equal 12, amounts.size
    assert_operator amounts.first, :<, amounts[5]
    assert_operator amounts.last, :<, amounts[5]
  end

  test "editing a trade shows the spread its money was laid down with" do
    project = create_project
    discipline = project.trade_disciplines.find_by(code: "structure")
    trade = add_trade(project, discipline: discipline, name: "Curved", amount: "600,000",
                      starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 12, 31), spread: "s_curve")

    get edit_project_trade_path(project, trade)

    assert_response :success
    assert_select "select#trade_spread option[selected][value='s_curve']"
  end

  test "a trade's money can be one amount on a date" do
    project = create_project
    discipline = project.trade_disciplines.find_by(code: "fit-out")

    trade = add_trade(project, discipline: discipline, name: "Joinery", amount: "250,000",
                      spread: "on_date", occurs_on: "2027-03-15")

    assert_equal 250_000_00, trade.total_cents
    assert_equal 1, trade.trade_costs.count
    assert_equal "project_total", trade.trade_costs.first.basis
    assert_equal Date.new(2027, 3, 15), trade.trade_costs.first.occurs_on
  end

  test "a trade without dates can still carry a whole-of-project amount" do
    project = create_project
    discipline = project.trade_disciplines.find_by(code: "preliminaries")

    trade = add_trade(project, discipline: discipline, name: "Insurance", starts_on: nil, finishes_on: nil,
                      amount: "45,000", spread: "on_date", occurs_on: "2027-02-01")

    assert_equal 45_000_00, trade.total_cents
  end

  test "editing a trade replaces its money" do
    project = create_project
    discipline = project.trade_disciplines.find_by(code: "structure")
    trade = add_trade(project, discipline: discipline)

    patch project_trade_path(project, trade), params: {
      trade: { trade_discipline_id: discipline.id, name: "Formwork (revised)",
               starts_on: trade.starts_on, finishes_on: trade.finishes_on, cost_model: "time_driven",
               rate_basis: "day", amount: "300,000", spread: "monthly" }
    }

    assert_redirected_to project_path(project)
    assert_equal "Formwork (revised)", trade.reload.name
    assert_equal 300_000_00, trade.total_cents
  end

  test "a recorded delay stretches the forecast without changing the total" do
    project = create_project
    discipline = project.trade_disciplines.find_by(code: "structure")
    add_trade(project, discipline: discipline)

    post project_delays_path(project), params: {
      project_delay: { kind: "weather", label: "March rain", starts_on: "2027-03-01",
                       finishes_on: "2027-03-31", days_lost: 5, scope: "project", method: "stretch" }
    }

    assert_redirected_to project_path(project)
    assert_equal 1, project.delays.count

    get cash_flow_view_path(project)
    assert_response :success
    assert_select "h2", text: /Delays/
    assert_select "span", text: /Weather/
    result = CashFlowForecast.new(project.reload).call
    assert_equal result.baseline_total_cents, result.forecast_total_cents, "a delay moves money, adds none"
    assert_operator result.delayed_rows.size, :>=, 1
  end

  test "another organization's project is not reachable" do
    other = organizations(:globex).projects.create!(name: "Globex job")

    get project_path(other)
    assert_response :not_found
  end

  test "a member with no shared projects sees an empty list and cannot open a project" do
    project = create_project
    sign_in_as users(:verified_user)

    get projects_path
    assert_response :success
    assert_select "p", text: /No projects have been shared with you yet/
    assert_select "a[href=?]", project_path(project), count: 0

    get project_path(project)
    assert_response :not_found
  end

  test "the super admin has no organization to hold projects" do
    sign_in_as users(:super_admin_user)

    get projects_path
    assert_redirected_to admin_root_path
    assert_equal "Projects belong to an organization — sign in as one of its admins.", flash[:alert]
  end
end

# A project's cash flows: named views with their own stance. A new project starts
# with a default Balanced one; the stance decides the projected total at completion.
class AdminProjectStanceTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    sign_in_as @admin
  end

  test "a new project starts with no cash flows until the first is created" do
    post projects_path, params: { project: { name: "Stance job", currency: "AUD",
                                             working_days: %w[1 2 3 4 5] } }
    project = Project.find_by!(name: "Stance job")

    assert_empty project.cash_flows
    assert_nil project.default_cash_flow
    get project_path(project)
    assert_redirected_to new_project_cash_flow_path(project)
    follow_redirect!
    assert_response :success
    assert_select "h1", text: "Create your first cash flow"
  end

  test "the project page shows the projected total with its allowance" do
    project = Project.create!(organization: organizations(:acme), name: "Stance page")
    cash_flow = ensure_cash_flow(project)
    cash_flow.update!(forecast_stance: "conservative")
    discipline = project.trade_disciplines.find_by(code: "structure")
    trade = discipline.trades.create!(name: "FRP", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 26))
    trade.set_cost!(amount_cents: 100_000_00)

    get overview_project_path(project)

    assert_response :success
    assert_select "p", text: /Forecast at completion/
    assert_select "p", text: /\$105,000\.00/ # 100k + 5%
  end

  test "a custom stance keeps the numbers submitted" do
    project = Project.create!(organization: organizations(:acme), name: "Custom stance")
    discipline = project.trade_disciplines.find_by(code: "structure")
    discipline.trades.create!(name: "FRP", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 26))
      .set_cost!(amount_cents: 50_000_00)
    cash_flow = ensure_cash_flow(project)

    patch project_cash_flow_path(project, cash_flow), params: {
      cash_flow: { name: cash_flow.name, forecast_stance: "custom", contingency_pct: 10,
                   include_provisional_sums: "0" }
    }
    cash_flow.reload

    assert_equal "custom", cash_flow.forecast_stance
    assert_equal 10.0, cash_flow.contingency_pct.to_f
    assert_not cash_flow.include_provisional_sums

    get overview_project_path(project)
    assert_select "p", text: /\$55,000\.00/
  end
end

# The cash flow as a document: PDF for the client, CSV for a spreadsheet.
class AdminProjectReportTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    sign_in_as @admin
    @project = Project.create!(organization: organizations(:acme), name: "Report job", client_name: "Sample Client")
    discipline = @project.trade_disciplines.find_by(code: "structure")
    trade = discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 3, 31))
    trade.set_cost!(amount_cents: 300_000_00)
    @project.delays.create!(kind: "weather", label: "March rain", starts_on: Date.new(2027, 2, 1),
                            finishes_on: Date.new(2027, 2, 28), days_lost: 5, scope: "project")
  end

  test "the cash flow report is a PDF" do
    get cash_flow_project_path(@project, format: :pdf)

    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert response.body.start_with?("%PDF"), "a real PDF, not an HTML error page"
    assert_match(/cash-flow/, response.headers["Content-Disposition"])
  end

  test "the cash flow is also CSV: baseline, forecast and the change" do
    get cash_flow_project_path(@project, format: :csv)

    assert_response :success
    assert_equal "text/csv", response.media_type
    lines = response.body.lines
    assert_match(/Month,Baseline,Forecast,Change,Cumulative forecast/, lines.first)
    # $300k spread evenly over Jan-Mar 2027 lands as $100k in each month.
    assert_match(/\A2027-01,/, lines[1])
    assert_match(/Total,30000000,30000000,0,30000000/, response.body)
  end

  test "another organization's cash flow is not reachable" do
    other = organizations(:globex).projects.create!(name: "Globex cash")

    get cash_flow_project_path(other, format: :pdf)
    assert_response :not_found
  end

  test "a member without access to a project cannot download its report" do
    sign_in_as users(:verified_user)

    get cash_flow_project_path(@project, format: :pdf)
    assert_response :not_found
  end
end

class AdminProjectProgrammeImportTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    sign_in_as @admin
    @project = Project.create!(organization: organizations(:acme), name: "Programme page #{SecureRandom.hex(3)}")
    @trade = @project.trade_disciplines.find_by(code: "excavation-and-shoring")
                      .trades.create!(name: "Piling and Shotcrete", starts_on: Date.new(2026, 1, 5),
                                      finishes_on: Date.new(2026, 1, 30))
  end

  def upload
    post import_project_path(@project), params: {
      programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"),
                                              "text/xml", original_filename: "programme.xml")
    }
  end

  test "uploading a programme dates the trades from its activities" do
    upload

    assert_redirected_to project_imports_path(@project)
    assert_match(/programme: 5 activities/, flash[:notice])
    assert_equal 5, @project.reload.activities.count
    assert_equal Date.new(2026, 6, 18), @trade.reload.starts_on
    assert_equal Date.new(2026, 9, 4), @trade.finishes_on
    assert @project.programme_imported_at.present?
  end

  test "the Imports page shows the programme and which trades it dated" do
    upload

    get project_imports_path(@project)

    assert_response :success
    assert_select "span", text: /5 activities imported/
    assert_select "span", text: /programme/
  end

  test "no file is refused without creating anything" do
    post import_project_path(@project), params: {}

    assert_redirected_to project_imports_path(@project)
    assert_equal "Upload the cash flow workbook (.xlsx), the programme (.pdf or .xml), or both.", flash[:alert]
    assert_equal 0, @project.activities.count
  end

  test "an unreadable programme is reported, not raised" do
    post import_project_path(@project), params: {
      programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"),
                                              "text/plain", original_filename: "programme.xml")
    }

    assert_redirected_to project_imports_path(@project)
    assert_match(/programme had no tasks in it/, flash[:alert])
  end

  test "another organization's project cannot be given a programme" do
    other = organizations(:globex).projects.create!(name: "Globex programme")

    post import_project_path(other), params: {
      programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"),
                                              "text/xml", original_filename: "programme.xml")
    }

    assert_response :not_found
  end
end

# Drilling into the trade structure: search the disciplines, open one, search its trades.
class AdminTradeDisciplinesTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:admin_user)
    @project = Project.create!(organization: organizations(:acme), name: "Discipline list #{SecureRandom.hex(3)}")
    @fit_out = @project.trade_disciplines.find_by(code: "fit-out")
    @structure = @project.trade_disciplines.find_by(code: "structure")

    @paint = @fit_out.trades.create!(name: "Painting", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 26))
    @paint.set_cost!(amount_cents: 50_000_00)
    @joinery = @fit_out.trades.create!(name: "Joinery Subcontractor", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 2, 26))
    @joinery.set_cost!(amount_cents: 80_000_00)
    @formwork = @structure.trades.create!(name: "Formwork / Jump form", starts_on: Date.new(2027, 1, 4),
                                          finishes_on: Date.new(2027, 2, 26))
    @formwork.set_cost!(amount_cents: 120_000_00)
  end

  test "the project page links to the trade disciplines page" do
    get cash_flow_view_path(@project)

    assert_response :success
    assert_select "a[href=?]", project_trade_disciplines_path(@project), text: /Trade disciplines/
    # The trade disciplines live on their own page now, not on the project page.
    assert_select "table", text: /Formwork/, count: 0
  end

  test "the trade disciplines page lists every discipline collapsed, with its totals" do
    get project_trade_disciplines_path(@project)

    assert_response :success
    assert_select "h1", text: /Trade disciplines/
    assert_select "summary", text: /Fit Out/
    assert_select "summary", text: /Structure/
    assert_match "$130,000.00", response.body
    assert_select "details[open]", count: 0
  end

  test "a discipline opens in place to its trades and their money" do
    get project_trade_disciplines_path(@project)

    assert_response :success
    assert_select "details td a", text: /Painting/
    assert_select "details td a", text: /Joinery Subcontractor/
    assert_select "details td a", text: /Formwork \/ Jump form/
    assert_select "details td", text: "\$50,000.00"
    assert_select "p", text: /No trades in this discipline yet/
    assert_select "a[href=?]", project_trade_discipline_path(@project, @fit_out), text: /Open discipline page/
  end

  test "a discipline is found by its own name and opens with the matches" do
    get project_trade_disciplines_path(@project), params: { query: "fit" }

    assert_response :success
    assert_select "details[open] summary", text: /Fit Out/
    assert_select "summary", text: /Structure/, count: 0
  end

  test "a discipline is found by a trade inside it, and the matching trade is named and expanded" do
    @joinery.trade_activities.create!(name: "Joinery fitout", amount_cents: 20_000_00,
                                      starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 26),
                                      spread: "even")

    get project_trade_disciplines_path(@project), params: { query: "joinery" }

    assert_response :success
    assert_select "details[open] summary", text: /Fit Out/
    assert_select "p", text: /matches: Joinery Subcontractor/
    assert_select "summary", text: /Structure/, count: 0
    assert_select "button[aria-controls='trade-activities-#{@joinery.id}'][aria-expanded='true']"
    assert_select "tr[data-trade-activity-row] td", text: /Joinery fitout/
    assert_select "tr[data-disclosure-id='#{@joinery.id}'][hidden]", count: 0
  end

  test "a search that matches nothing says so" do
    get project_trade_disciplines_path(@project), params: { query: "no-such-trade" }

    assert_response :success
    assert_select "p", text: /No trade discipline or trade matches/
  end

  test "a discipline opens to its trades" do
    get project_trade_discipline_path(@project, @fit_out)

    assert_response :success
    assert_select "h1", text: /Fit Out/
    assert_select "td", text: /Painting/
    assert_select "td", text: /Joinery Subcontractor/
    assert_select "td", text: /Formwork/, count: 0
    assert_match "$130,000.00", response.body
  end

  test "trades inside a discipline can be searched" do
    get project_trade_discipline_path(@project, @fit_out), params: { query: "join" }

    assert_response :success
    assert_select "td", text: /Joinery Subcontractor/
    assert_select "td", text: /Painting/, count: 0
  end

  test "a trade dated from the programme shows its activity count" do
    activity = @project.activities.create!(name: "Painting", starts_on: Date.new(2027, 3, 1),
                                           finishes_on: Date.new(2027, 4, 30), outline_level: 3)
    @paint.activity_links.create!(activity: activity, origin: "manual")
    @paint.apply_activity_dates!

    get project_trade_discipline_path(@project, @fit_out)

    assert_select "span", text: /1 activity/
  end

  test "another organization's discipline is not reachable" do
    other = organizations(:globex).projects.create!(name: "Globex list")
    discipline = other.trade_disciplines.first

    get project_trade_discipline_path(other, discipline)
    assert_response :not_found
  end
end

# Opening one trade: its money by month, its dates, and the activities it comes from.
class AdminTradeShowTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:admin_user)
    @project = Project.create!(organization: organizations(:acme), name: "Trade page #{SecureRandom.hex(3)}")
    @discipline = @project.trade_disciplines.find_by(code: "fit-out")
    @trade = @discipline.trades.create!(name: "Painting", starts_on: Date.new(2027, 1, 4),
                                        finishes_on: Date.new(2027, 3, 31))
    @trade.set_cost!(amount_cents: 300_000_00)
  end

  test "the trade page shows its money by month" do
    get project_trade_path(@project, @trade)

    assert_response :success
    assert_select "h1", text: /Painting/
    assert_select "p", text: /\$300,000\.00/
    # Three months at $100k; the running total after two of them is $200k.
    assert_select "td", text: /Jan 2027/
    assert_select "td", text: /Mar 2027/
    assert_select "td", text: /\$100,000\.00/, minimum: 3
    assert_select "td", text: /\$200,000\.00/, count: 1
  end

  test "the discipline page opens the trade" do
    get project_trade_discipline_path(@project, @discipline)

    assert_response :success
    assert_select "a[href=?]", project_trade_path(@project, @trade), text: "Painting"
  end

  test "linked programme activities show under the trade on Trade disciplines, not the trade page" do
    activity = @project.activities.create!(name: "Painting Level 3", starts_on: Date.new(2027, 2, 1),
                                           finishes_on: Date.new(2027, 4, 30), outline_level: 3)
    @trade.activity_links.create!(activity: activity, origin: "manual")
    @trade.apply_activity_dates!
    @project.delays.create!(kind: "weather", label: "Wet week", starts_on: Date.new(2027, 2, 1),
                            finishes_on: Date.new(2027, 2, 28), days_lost: 5, scope: "project")

    get project_trade_path(@project, @trade)
    assert_response :success
    assert_select "p", text: /Painting Level 3/, count: 0
    assert_match(/from the programme/, response.body)
    assert_select "p", text: /Wet week/
    assert_match(/5 days/, response.body)

    get project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_response :success
    assert_select "tr[data-programme-activity-row='#{activity.id}']", text: /Painting Level 3/
    assert_select "tr[data-programme-activity-row='#{activity.id}']", text: /manual/
    assert_select "tr[data-programme-activity-row='#{activity.id}'] form[action^=?]",
                  project_trade_activity_link_path(@project, @trade, @trade.activity_links.sole)
  end

  test "a trade with no money says so rather than failing" do
    empty = @discipline.trades.create!(name: "Blinds", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 29))

    get project_trade_path(@project, empty)

    assert_response :success
    assert_select "p", text: /No money on this trade yet/
    assert_select "form[action=?]", project_trade_activity_links_path(@project, empty), count: 0
  end

  test "another organization's trade is not reachable" do
    other = organizations(:globex).projects.create!(name: "Globex trade page")
    trade = other.trade_disciplines.first.trades.create!(name: "X", starts_on: Date.new(2027, 1, 4),
                                                         finishes_on: Date.new(2027, 1, 29))

    get project_trade_path(other, trade)
    assert_response :not_found
  end
end

# Linking a trade to programme activities by hand.
class AdminTradeActivityLinkingTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:admin_user)
    @project = Project.create!(organization: organizations(:acme), name: "Linking #{SecureRandom.hex(3)}")
    @trade = @project.trade_disciplines.find_by(code: "structure").trades.create!(
      name: "Formwork / Jump form", starts_on: Date.new(2026, 1, 5), finishes_on: Date.new(2026, 2, 27)
    )
    @trade.set_cost!(amount_cents: 120_000_00)
    @frp3 = @project.activities.create!(name: "FRP Level 3", starts_on: Date.new(2027, 2, 1),
                                        finishes_on: Date.new(2027, 3, 31), outline_level: 3)
    @frp4 = @project.activities.create!(name: "FRP Level 4", starts_on: Date.new(2027, 3, 15),
                                        finishes_on: Date.new(2027, 5, 20), outline_level: 3)
    @other = @project.activities.create!(name: "Landscaping Works", starts_on: Date.new(2028, 10, 1),
                                         finishes_on: Date.new(2028, 10, 31), outline_level: 3)
  end

  test "searching the programme on Trade disciplines finds unlinked activities" do
    get project_trade_disciplines_path(@project), params: {
      activity_query: "frp", search_trade_id: @trade.id, open_trade: @trade.id
    }

    assert_response :success
    assert_select "p", text: /FRP Level 3/
    assert_select "p", text: /FRP Level 4/
    assert_select "p", text: /Landscaping Works/, count: 0
  end

  test "linking an activity by hand dates the trade and marks the link manual" do
    post project_trade_activity_links_path(@project, @trade, activity_id: @frp3.id)

    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    link = @trade.activity_links.find_by!(activity: @frp3)
    assert_equal "manual", link.origin
    assert_equal Date.new(2027, 2, 1), @trade.reload.starts_on
    assert_equal Date.new(2027, 3, 31), @trade.finishes_on
    assert @trade.manually_linked?
  end

  test "a second linked activity widens the span to cover both" do
    post project_trade_activity_links_path(@project, @trade, activity_id: @frp3.id)
    post project_trade_activity_links_path(@project, @trade, activity_id: @frp4.id)

    assert_equal Date.new(2027, 2, 1), @trade.reload.starts_on
    assert_equal Date.new(2027, 5, 20), @trade.finishes_on
  end

  test "a hand-curated trade is left alone by a programme re-import" do
    post project_trade_activity_links_path(@project, @trade, activity_id: @frp3.id)

    # The programme arrives later and would have matched this trade by name.
    @project.activities.create!(name: "Formwork / Jump form", starts_on: Date.new(2026, 6, 1),
                                finishes_on: Date.new(2026, 7, 31), outline_level: 3)
    ProgrammeImport.new(project: @project.reload, format: :xml).import_rows([])

    assert_equal [ @frp3.id ], @trade.reload.activities.pluck(:id)
    assert_equal Date.new(2027, 2, 1), @trade.starts_on
  end

  test "unlinking an activity recalculates the dates from what is left" do
    post project_trade_activity_links_path(@project, @trade, activity_id: @frp3.id)
    post project_trade_activity_links_path(@project, @trade, activity_id: @frp4.id)
    link = @trade.activity_links.find_by!(activity: @frp4)

    delete project_trade_activity_link_path(@project, @trade, link)

    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_equal [ @frp3.id ], @trade.reload.activities.pluck(:id)
    assert_equal Date.new(2027, 3, 31), @trade.finishes_on
  end

  test "unlinking the last activity leaves the dates as they were" do
    post project_trade_activity_links_path(@project, @trade, activity_id: @frp3.id)
    link = @trade.activity_links.find_by!(activity: @frp3)

    delete project_trade_activity_link_path(@project, @trade, link)

    assert_equal 0, @trade.reload.activities.count
    assert_equal Date.new(2027, 2, 1), @trade.starts_on, "nothing left to calculate from"
    assert_match(/dates stay as they were/, flash[:notice])
  end

  test "linked activities drop out of the search results" do
    post project_trade_activity_links_path(@project, @trade, activity_id: @frp3.id)

    get project_trade_disciplines_path(@project), params: {
      activity_query: "frp", search_trade_id: @trade.id, open_trade: @trade.id
    }

    # FRP Level 3 appears once (in the linked rows), FRP Level 4 once (as a search hit).
    assert_select "p", text: /FRP Level 4/, count: 1
    assert_select "p", text: /FRP Level 3/, count: 1
  end

  test "another organization's activity cannot be linked" do
    other = organizations(:globex).projects.create!(name: "Globex linking")
    foreign = other.activities.create!(name: "FRP Level 9", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 1, 29))

    post project_trade_activity_links_path(@project, @trade, activity_id: foreign.id)
    assert_response :not_found
  end
end

# Delays are one section with a kind: weather is the first, others can follow.
# Recorded delays: one section on the project, weather the first kind.
class AdminProjectDelaysTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:admin_user)
    @project = Project.create!(organization: organizations(:acme), name: "Delays #{SecureRandom.hex(3)}")
    @trade = @project.trade_disciplines.find_by(code: "structure").trades.create!(
      name: "Formwork", starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 4, 30)
    )
    @trade.set_cost!(amount_cents: 60_000_00)
  end

  test "the project page has one Delays section with a kind to choose" do
    get cash_flow_view_path(@project)

    assert_response :success
    assert_select "h2", text: /Delays/
    assert_select "select[name='project_delay[kind]'] option", text: "Weather"
    assert_select "input[type=submit][value='Record delay']"
  end

  test "a weather delay is recorded and stretches the forecast" do
    post project_delays_path(@project), params: {
      project_delay: { kind: "weather", label: "March rain", starts_on: "2027-03-08",
                       finishes_on: "2027-03-12", days_lost: 5, scope: "project", method: "stretch" }
    }

    assert_redirected_to project_path(@project)
    assert_match(/Weather delay recorded: 5 days/, flash[:notice])
    delay = @project.delays.sole
    assert_equal "weather", delay.kind

    get cash_flow_view_path(@project)
    assert_select "li p", text: /March rain/
    assert_select "p", text: /5 days/
    result = CashFlowForecast.new(@project.reload).call
    assert_equal result.baseline_total_cents, result.forecast_total_cents
  end

  test "a half-day delay is accepted and shown as a half day" do
    post project_delays_path(@project), params: {
      project_delay: { kind: "weather", label: "Wet morning", starts_on: "2027-03-08",
                       finishes_on: "2027-03-09", days_lost: "1.5", scope: "project", method: "stretch" }
    }

    assert_match(/Weather delay recorded: 1.5 days/, flash[:notice])
    assert_equal BigDecimal("1.5"), @project.delays.sole.days_lost

    get cash_flow_view_path(@project)
    assert_select "p", text: /1.5 days/
  end

  test "a delay with an unknown kind is refused" do
    assert_no_difference -> { @project.delays.count } do
      post project_delays_path(@project), params: {
        project_delay: { kind: "strike", starts_on: "2027-03-08", finishes_on: "2027-03-12",
                         days_lost: 2, scope: "project" }
      }
    end

    assert_redirected_to project_path(@project)
    assert_match(/Kind is not included in the list/, flash[:alert])
  end

  test "removing a delay returns the forecast to the baseline" do
    delay = @project.delays.create!(kind: "weather", starts_on: Date.new(2027, 3, 8),
                                    finishes_on: Date.new(2027, 3, 12), days_lost: 5, scope: "project")

    delete project_delay_path(@project, delay)

    assert_redirected_to project_path(@project)
    assert_equal 0, @project.delays.count
    assert_equal 0, CashFlowForecast.new(@project.reload).call.delta_total_cents
  end

  test "a delay for one discipline touches only that discipline's trades" do
    fitout = @project.trade_disciplines.find_by(code: "fit-out")
    other = fitout.trades.create!(name: "Painting", starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 4, 30))
    other.set_cost!(amount_cents: 30_000_00)
    @project.delays.create!(kind: "weather", starts_on: Date.new(2027, 3, 8), finishes_on: Date.new(2027, 3, 12),
                            days_lost: 4, scope: "discipline", trade_discipline: @trade.trade_discipline)

    result = CashFlowForecast.new(@project.reload).call

    assert_equal 4, result.rows.find { |r| r.trade == @trade }.delay_days
    assert_equal 0, result.rows.find { |r| r.trade == other }.delay_days
  end
end

# Importing the cash flow workbook from the project page: structure and money in one upload.
class AdminCashFlowImportTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:admin_user)
    @project = Project.create!(organization: organizations(:acme), name: "Workbook #{SecureRandom.hex(3)}")
  end

  # The parse itself is covered by TradeStructureImporterTest; here the wiring is under
  # test — a real .xlsx in the repo would be client data.
  def small_rows
    jan = Date.new(2027, 1, 1)
    feb = Date.new(2027, 2, 1)
    [
      [ "", "ID", "ITEM", "AMOUNT", jan, feb ],
      [ "", "", "Excavation and Shoring", nil, nil, nil ],
      [ "", "2", "Excavation", 30_000.0, 20_000.0, 10_000.0 ],
      [ "", "3", "Piling and Shotcrete", 12_000.0, 6_000.0, 6_000.0 ],
      [ "", "", "Total Contract Works", 42_000.0, nil, nil ]
    ]
  end

  def upload_workbook
    TradeStructureImporter.stub(:from_xlsx, ->(_path, project:) {
      importer = TradeStructureImporter.new(project: project)
      importer.import(small_rows)
      importer
    }) do
      post import_project_path(@project), params: {
        workbook: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "text/plain",
                                               original_filename: "cashflow.xlsx")
      }
    end
  end

  test "the Imports page offers one import form with both files; the project page does not" do
    get project_imports_path(@project)

    assert_response :success
    assert_select "input[type=file][name='workbook']"
    assert_select "input[type=file][name='programme']"
    assert_select "input[type=submit][value='Import']"

    get project_path(@project)
    assert_redirected_to new_project_cash_flow_path(@project)
    follow_redirect!
    assert_response :success
    assert_select "form[action=?]", import_project_path(@project), count: 0
    assert_select "input[type=file][name='workbook']", count: 0
  end

  test "the import form carries a hidden working bar that shows while the import runs" do
    get project_imports_path(@project)

    form = css_select("form[data-controller~='import-progress']").first
    assert form, "the import form must be wired to the import-progress controller"
    assert form.at_css("input[type=submit][data-import-progress-target='submit']")

    panel = form.at_css("[data-import-progress-target='panel']")
    assert panel, "the working bar panel must sit inside the form so the controller can reach it"
    assert_includes panel["class"], "hidden", "the working bar stays hidden until Import is pressed"
    assert panel.at_css("[role='progressbar']")
    assert_includes panel.text, "DoshDeck is reading the workbook and the programme"
  end

  test "uploading a workbook brings in the structure and the money" do
    upload_workbook

    assert_redirected_to project_imports_path(@project)
    assert_match(/cash flow: 2 trades/, flash[:notice])
    excavation = @project.trade_disciplines.find_by(code: "excavation-and-shoring")
    assert_equal %w[Excavation Piling\ and\ Shotcrete], excavation.trades.ordered.map(&:name)
    assert_equal 42_000_00, @project.total_cents
  end

  test "no file is refused without creating anything" do
    post import_project_path(@project), params: {}

    assert_redirected_to project_imports_path(@project)
    assert_equal "Upload the cash flow workbook (.xlsx), the programme (.pdf or .xml), or both.", flash[:alert]
    assert_equal 0, @project.trades.count
  end

  test "a programme dropped in the workbook field is placed in the programme field" do
    post import_project_path(@project), params: {
      workbook: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"),
                                             "text/xml", original_filename: "programme.xml")
    }

    assert_redirected_to project_imports_path(@project)
    assert_match(/placed by their type/, flash[:notice])
    assert_equal 5, @project.activities.count
  end

  test "a workbook dropped in the programme field is placed in the workbook field" do
    TradeStructureImporter.stub(:from_xlsx, ->(_path, project:) {
      importer = TradeStructureImporter.new(project: project)
      importer.import(small_rows)
      importer
    }) do
      post import_project_path(@project), params: {
        programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "text/plain",
                                                original_filename: "cashflow.xlsx")
      }
    end

    assert_redirected_to project_imports_path(@project)
    assert_match(/placed by their type/, flash[:notice])
    assert_equal 2, @project.trades.count
  end

  test "both files swapped are still read the right way round" do
    TradeStructureImporter.stub(:from_xlsx, ->(_path, project:) {
      importer = TradeStructureImporter.new(project: project)
      importer.import(small_rows)
      importer
    }) do
      post import_project_path(@project), params: {
        workbook: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"),
                                               "text/xml", original_filename: "programme.xml"),
        programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "text/plain",
                                                original_filename: "cashflow.xlsx")
      }
    end

    assert_redirected_to project_imports_path(@project)
    assert_equal 2, @project.trades.count
    assert_equal 5, @project.activities.count
    assert_match(/placed by their type/, flash[:notice])
  end

  test "a programme uploaded before the workbook is kept, and the workbook dates the trades" do
    post import_project_path(@project), params: {
      programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"),
                                              "text/xml", original_filename: "programme.xml")
    }

    assert_redirected_to project_imports_path(@project)
    assert_match(/5 activities saved — import the cash flow workbook/, flash[:notice])
    assert_equal 5, @project.activities.count
    report = @project.imports.latest_first.first
    assert report.awaiting_workbook?
    assert_equal "awaiting the workbook", report.correlation_label

    get cash_flow_view_path(@project)
    assert_select "a[href=?]", project_imports_path(@project), text: "Imports"

    get project_imports_path(@project)
    assert_select "h2", text: /Awaiting the workbook/

    TradeStructureImporter.stub(:from_xlsx, ->(_path, project:) {
      importer = TradeStructureImporter.new(project: project)
      importer.import([
        [ "", "ID", "ITEM", "AMOUNT", Date.new(2027, 1, 1), Date.new(2027, 2, 1) ],
        [ "", "", "Structure", nil, nil, nil ],
        [ "", "19", "Formwork", 30_000.0, 20_000.0, 10_000.0 ]
      ])
      importer
    }) do
      post import_project_path(@project), params: {
        workbook: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "text/plain",
                                               original_filename: "cashflow.xlsx")
      }
    end

    assert_match(/programme: 1 of 1 trades dated from the programme already imported/, flash[:notice])
    trade = @project.trades.find_by!(name: "Formwork")
    assert trade.programme_dated?, "the workbook arriving later dated the trade"
    assert_equal Date.new(2027, 2, 25), trade.starts_on
  end

  test "a file of the wrong kind is refused by name" do
    post import_project_path(@project), params: {
      programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "text/plain",
                                              original_filename: "notes.txt")
    }

    assert_redirected_to project_imports_path(@project)
    assert_match(/notes\.txt/, flash[:alert])
    assert_match(/\.pdf printout or Microsoft Project \.xml/, flash[:alert])
  end

  test "another organization's project cannot be given a workbook" do
    other = organizations(:globex).projects.create!(name: "Globex workbook")

    post import_project_path(other), params: {
      workbook: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "text/plain",
                                             original_filename: "cashflow.xlsx")
    }

    assert_response :not_found
  end
end

# After an import: what each file brought in, and the trades the programme could not
# correlate are named, not silently left on their money-derived dates.
class AdminImportReportTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:admin_user)
    @project = Project.create!(organization: organizations(:acme), name: "Report #{SecureRandom.hex(3)}")
    @discipline = @project.trade_disciplines.find_by(code: "structure")
    @matched = @discipline.trades.create!(name: "Formwork", starts_on: Date.new(2026, 1, 5), finishes_on: Date.new(2026, 1, 30))
    @matched.set_cost!(amount_cents: 100_000_00)
    @unmatched = @discipline.trades.create!(name: "Painting", starts_on: Date.new(2026, 2, 2), finishes_on: Date.new(2026, 2, 27))
    @unmatched.set_cost!(amount_cents: 50_000_00)
  end

  def upload(programme: true, workbook: false)
    params = {}
    if programme
      params[:programme] = Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"),
                                                        "text/xml", original_filename: "programme.xml")
    end
    params[:workbook] = Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "text/plain",
                                                     original_filename: "cashflow.xlsx") if workbook
    post import_project_path(@project), params: params
  end

  test "the import records what it did and who could not be matched" do
    upload

    report = @project.imports.latest_first.first
    assert_equal "programme.xml", report.programme_filename
    assert_equal 5, report.activities
    assert_equal 2, report.total_trades
    assert_equal 1, report.dated_trades
    assert_equal [ "Painting" ], report.unmatched_trades
    assert report.partially_correlated?
  end

  test "the project page links to the import report from its menu, with no strip or duplicate import card" do
    upload

    get cash_flow_view_path(@project)

    assert_response :success
    assert_select "a[href=?]", project_imports_path(@project), text: "Imports"
    assert_select "section#import", count: 0
    refute_match(/Last import/, response.body)
    refute_match(/View import report/, response.body)
    # The detail lives on the report page.
    refute_match(/were not matched to an activity/, response.body)
  end

  test "the report page shows the files, the numbers and the unmatched trades" do
    upload

    get project_imports_path(@project)

    assert_response :success
    assert_select "h1", text: "Import report"
    assert_select "h2", text: /Partially correlated/
    assert_select "p", text: /1 of 2 trades were dated from the programme/
    assert_select "p", text: /programme\.xml/
    assert_select "div", text: /1 of 2/
    assert_select "td", text: /Painting/
    assert_select "td", text: /Structure/
    assert_select "a[href=?]", edit_project_trade_path(@project, @unmatched), text: /Edit trade/
    # The pattern can be edited right here, and the activity list is there to link by hand.
    assert_select "form[action=?] input[name='activity_pattern']", match_trade_project_imports_path(@project)
    assert_select "form[action=?] input[name='trade_id'][value=?]", match_trade_project_imports_path(@project), @unmatched.id.to_s
    assert_select "h2", text: /Activities not linked to a trade/
    assert_select "form[action=?] select[name='trade_id']", link_activity_project_imports_path(@project)
    assert_select "h2", text: /Import history/
    assert_select "td", text: /Viewing/
  end

  test "the report's sections fold away and start collapsed" do
    upload

    get project_imports_path(@project)

    assert_response :success
    # The unmatched trades, unlinked activities and history are native details/summary
    # panels, collapsed to start with.
    assert_select "details", count: 3
    assert_select "details[open]", count: 0
    assert_select "summary h2", text: /the programme could not find/
    assert_select "summary h2", text: /Activities not linked to a trade/
    assert_select "summary h2", text: /Import history/

    # A search on the unlinked activities opens its panel so the results are visible.
    get project_imports_path(@project), params: { activity_query: "excav" }
    assert_select "details[open]", count: 1
    assert_select "details[open] summary h2", text: /Activities not linked to a trade/
  end

  test "a match pattern edited on the report page re-matches the trade straight away" do
    upload
    report = @project.imports.latest_first.first

    post match_trade_project_imports_path(@project), params: {
      trade_id: @unmatched.id, activity_pattern: "excavation", import_id: report.id
    }

    assert_redirected_to project_import_path(@project, report)
    assert_match(/Matched 1 activity to 'Painting'/, flash[:notice])
    @unmatched.reload
    assert_equal "excavation", @unmatched.activity_pattern
    assert_equal 1, @unmatched.activities.count
    assert @unmatched.programme_dated?
    assert_equal @unmatched.activities.minimum(:starts_on), @unmatched.starts_on

    follow_redirect!
    assert_select "p", text: /now dated from the programme/
    assert_select "span", text: /Currently 2 of 2 trades dated from the programme/
  end

  test "a match pattern that matches nothing is saved with a warning" do
    upload

    post match_trade_project_imports_path(@project), params: {
      trade_id: @unmatched.id, activity_pattern: "no such activity anywhere"
    }

    assert_redirected_to project_imports_path(@project)
    assert_match(/no programme activity matched it/, flash[:alert])
    assert_equal "no such activity anywhere", @unmatched.reload.activity_pattern
    assert_equal 0, @unmatched.activities.count
  end

  test "an unlinked activity can be linked to a trade from the report page" do
    upload
    activity = @project.activities.dated.where(summary: false).where.missing(:activity_links).first
    assert activity, "the programme should leave at least one activity unlinked"

    post link_activity_project_imports_path(@project), params: {
      activity_id: activity.id, trade_id: @unmatched.id
    }

    assert_redirected_to project_imports_path(@project, anchor: "unlinked")
    assert_match(/Linked '#{Regexp.escape(activity.name)}' to 'Painting'/, flash[:notice])
    @unmatched.reload
    assert @unmatched.manually_linked?
    assert_includes @unmatched.activity_ids, activity.id
    assert @unmatched.programme_dated?
  end

  test "linking an activity needs a trade" do
    upload
    activity = @project.activities.dated.where(summary: false).where.missing(:activity_links).first

    post link_activity_project_imports_path(@project), params: { activity_id: activity.id, trade_id: "" }

    assert_redirected_to project_imports_path(@project, anchor: "unlinked")
    assert_match(/Choose a trade to link/, flash[:alert])
    assert_equal 0, @unmatched.activities.count
  end

  test "a programme that matches nothing is reported as not correlated" do
    project = Project.create!(organization: organizations(:acme), name: "Unmatched #{SecureRandom.hex(3)}")
    trade = project.trade_disciplines.find_by(code: "fit-out").trades.create!(
      name: "Granite Benches", starts_on: Date.new(2026, 1, 5), finishes_on: Date.new(2026, 1, 30)
    )
    trade.set_cost!(amount_cents: 10_000_00)

    post import_project_path(project), params: {
      programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"),
                                              "text/xml", original_filename: "programme.xml")
    }

    assert_redirected_to project_imports_path(project)
    assert_match(/could not be correlated/, flash[:alert])
    assert_match(/none of the 1 trades matched/, flash[:alert])
    report = project.imports.latest_first.first
    assert report.uncorrelated?
    assert_equal [ "Granite Benches" ], report.unmatched_trades

    get cash_flow_view_path(project)
    assert_select "a[href=?]", project_imports_path(project), text: "Imports"
    refute_match(/not correlated/i, response.body)

    get project_imports_path(project)
    assert_select "h2", text: /Not correlated/
    assert_select "p", text: /none of the 1 trade matched a programme activity/
    assert_select "td", text: /Granite Benches/
  end

  test "an import where everything matched is reported as correlated" do
    @unmatched.destroy
    upload

    get project_imports_path(@project)
    assert_select "h2", text: /Correlated/
    assert_match(/Every trade was dated from the programme/, response.body)
    assert_equal 1, @project.imports.latest_first.first.dated_trades
  end

  test "a programme imported before any trades says it is awaiting the workbook" do
    project = Project.create!(organization: organizations(:acme), name: "Awaiting #{SecureRandom.hex(3)}")

    post import_project_path(project), params: {
      programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"),
                                              "text/xml", original_filename: "programme.xml")
    }

    get project_imports_path(project)
    assert_response :success
    assert_select "h2", text: /Awaiting the workbook/
    assert_select "h2", text: /Activities not linked to a trade/
  end

  test "an earlier import opens from the history and links back to the latest" do
    upload
    older = @project.imports.create!(programme_filename: "old.xml", activities: 3, total_trades: 2,
                                     dated_trades: 2, unlinked_activities: 1, unmatched_trades: [],
                                     total_cents: 150_000_00, created_at: 2.days.ago)
    latest = @project.imports.latest_first.first

    get project_import_path(@project, older)
    assert_response :success
    assert_select "p", text: /Import of \d{2} \w{3} \d{2} \d{2}:\d{2}/
    assert_select "a[href=?]", project_imports_path(@project), text: /Latest report/
    assert_select "p", text: /programme\.xml/, count: 0

    get project_imports_path(@project)
    assert_select "a[href=?]", project_import_path(@project, older), text: /View/
    assert_select "a[href=?]", project_import_path(@project, latest), text: /View/, count: 0
  end

  test "a project with no imports says so on the report page" do
    get project_imports_path(@project)

    assert_response :success
    assert_select "p", text: /Nothing has been imported yet/
  end

  test "every unmatched trade name is kept, not just the first sixty" do
    names = (1..65).map { |n| format("Unmatched trade %02d", n) }
    names.each do |name|
      @discipline.trades.create!(name: name, starts_on: Date.new(2026, 1, 5), finishes_on: Date.new(2026, 1, 30))
    end

    upload

    report = @project.imports.latest_first.first
    assert_equal (names + [ "Painting" ]).sort, report.unmatched_trades.sort
  end
end

# Dates start at today rather than blank: the data date, a new trade, a delay window.
class AdminDateDefaultsTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:admin_user)
    @project = Project.create!(organization: organizations(:acme), name: "Dates #{SecureRandom.hex(3)}")
  end

  # "Today" is the day in the organization's own timezone — the screens render in it.
  def today
    Time.use_zone(organizations(:acme).resolved_time_zone) { Date.current }.iso8601
  end

  test "a new project's data date defaults to today" do
    get new_project_path

    assert_response :success
    assert_select "input[name='project[data_date]'][value=?]", today
  end

  test "creating a project without touching the date records today" do
    post projects_path, params: { project: { name: "Today job", currency: "AUD",
                                                   data_date: today, working_days: %w[1 2 3 4 5] } }

    assert_equal today, Project.find_by!(name: "Today job").data_date.iso8601
  end

  test "a new trade starts today" do
    get new_project_trade_path(@project)

    assert_response :success
    assert_select "input[name='trade[starts_on]'][value=?]", today
  end

  test "the delay form opens on today's window" do
    get cash_flow_view_path(@project)

    assert_response :success
    assert_select "input[name='project_delay[starts_on]'][value=?]", today
    assert_select "input[name='project_delay[finishes_on]'][value=?]", today
  end
end
