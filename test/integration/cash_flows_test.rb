# frozen_string_literal: true

require "test_helper"

# A project's cash flows: named views of the shared plan with their own stance,
# listed on the project page; one is the default shown on the projects list.
class CashFlowsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Cash flows #{SecureRandom.hex(3)}", currency: "AUD")
    @discipline = @project.trade_disciplines.find_by!(code: "structure")
    @trade = @discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                        finishes_on: Date.new(2027, 2, 26))
    @trade.set_cost!(amount_cents: 100_000_00)
    @default_flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced")
  end

  def default_flow = @default_flow

  def add_flow(name: "Aggressive", stance: "aggressive", **extra)
    @project.cash_flows.create!({ name: name, forecast_stance: stance }.merge(extra))
  end

  test "the project path opens the cash flow control overview" do
    sign_in_as @admin

    get project_path(@project)
    assert_redirected_to overview_project_path(@project)
    follow_redirect!
    assert_response :success
    assert_select "[data-cash-flow-dashboard] h1", text: "Cash flow control"
    assert_select "[data-project-menu] a.app-button--primary", text: "Overview", count: 1
  end

  test "a new cash flow copies the default's stance, then is named and tuned" do
    sign_in_as @admin

    get new_project_cash_flow_path(@project)
    assert_response :success
    assert_select "input[name='cash_flow[name]']"
    assert_select "select[name='cash_flow[forecast_stance]'] option[selected][value='balanced']"
    assert_select "input[name='cash_flow[contingency_pct]'][value='2.5']"
    assert_select "input[name='cash_flow[include_provisional_sums]'][checked]"

    assert_difference -> { CashFlow.count }, 1 do
      post project_cash_flows_path(@project), params: {
        cash_flow: { name: "Aggressive", forecast_stance: "aggressive" }
      }
    end
    flow = @project.cash_flows.find_by!(name: "Aggressive")
    assert_redirected_to summary_project_cash_flow_path(@project, flow)
    assert_equal 0.0, flow.contingency_pct.to_f
    assert_not flow.include_provisional_sums
    assert_not flow.default?

    assert_redirected_to summary_project_cash_flow_path(@project, flow)
    follow_redirect!
    assert_response :success
    assert_select "#summary-tiles"
    assert_select "a[href=?]", summary_project_cash_flow_path(@project, flow), text: "Summary"
    assert_select "button[aria-label='Reports menu']", text: "Reporting"
  end

  test "a cash flow is validated and errors re-render the form" do
    sign_in_as @admin

    assert_no_difference -> { CashFlow.count } do
      post project_cash_flows_path(@project), params: { cash_flow: { name: "", forecast_stance: "balanced" } }
    end
    assert_response :unprocessable_entity
    assert_select "li", text: /Name can't be blank/
  end

  test "editing a cash flow's name, stance and custom numbers" do
    sign_in_as @admin
    flow = add_flow(name: "Custom", stance: "custom", contingency_pct: 12.5, include_provisional_sums: false)

    get edit_project_cash_flow_path(@project, flow)
    assert_response :success
    assert_select "input[name='cash_flow[name]'][value='Custom']"

    patch project_cash_flow_path(@project, flow), params: {
      cash_flow: { name: "Conservative", forecast_stance: "conservative" }
    }
    assert_redirected_to summary_project_cash_flow_path(@project, flow)
    flow.reload
    assert_equal "Conservative", flow.name
    assert_equal "conservative", flow.forecast_stance
    assert_equal 5.0, flow.contingency_pct.to_f
    assert flow.include_provisional_sums
  end

  test "making a cash flow default switches plain project views and the projects list to it" do
    sign_in_as @admin
    balanced = default_flow
    aggressive = add_flow
    @org.projects.create!(name: "Second #{SecureRandom.hex(3)}", currency: "AUD")
    get projects_path
    assert_equal "Balanced", @project.reload.summary["stance_label"]

    patch make_default_project_cash_flow_path(@project, aggressive)
    assert_redirected_to summary_project_cash_flow_path(@project, aggressive)
    assert_match(/now the default cash flow/, flash[:notice])
    assert aggressive.reload.default?
    assert_not balanced.reload.default?

    get project_path(@project)
    assert_redirected_to overview_project_path(@project)
    follow_redirect!
    assert_select "[data-project-header]", text: /Aggressive/

    get projects_path
    summary = aggressive.reload.summary_data
    assert_equal "Aggressive", summary["stance_label"]
    assert_equal 0, summary["projected_cents"]
  end

  test "removing a cash flow requires typing its name first" do
    sign_in_as @admin

    get confirm_destroy_project_cash_flow_path(@project, default_flow)
    assert_response :success
    assert_select "h1", text: "Remove cash flow"
    assert_select "input[name='confirmation']"
    assert_match(/removes its trades, costs, activities, delays, variations, imports/, response.body)
    assert_select "code", text: "Balanced"
    assert_select "form[data-controller~='import-progress'][data-controller~='confirm-name'] [role='progressbar']"
    assert_select "input[data-confirm-name-target='input']"
    assert_select "input[type='submit'][data-confirm-name-target='submit'][data-import-progress-target='submit']"

    assert_no_difference -> { CashFlow.count } do
      delete project_cash_flow_path(@project, default_flow), params: { confirmation: "Balanced-ish" }
    end
    assert_response :unprocessable_entity
    assert_match(/Type &quot;Balanced&quot; exactly to confirm — nothing was deleted\./, response.body)
    assert default_flow.reload.persisted?

    assert_no_difference -> { CashFlow.count } do
      delete project_cash_flow_path(@project, default_flow)
    end
    assert_response :unprocessable_entity

    assert_difference -> { CashFlow.count }, -1 do
      delete project_cash_flow_path(@project, default_flow), params: { confirmation: "Balanced" }
    end
    assert_redirected_to project_path(@project)
    assert_match(/Cash flow 'Balanced' removed\. Its plan data was removed/, flash[:notice])
    assert_not CashFlow.exists?(default_flow.id)
    assert_equal 0, @project.cash_flows.count
  end

  test "removing the default promotes another; removing the last leaves the plan and skips the wizard" do
    sign_in_as @admin
    balanced = default_flow
    aggressive = add_flow

    delete project_cash_flow_path(@project, balanced), params: { confirmation: "Balanced" }
    assert_redirected_to project_path(@project)
    assert_match(/'Aggressive' is now the default/, flash[:notice])
    assert_not CashFlow.exists?(balanced.id)
    assert aggressive.reload.default?, "the remaining cash flow becomes default"

    assert_difference -> { CashFlow.count }, -1 do
      delete project_cash_flow_path(@project, aggressive), params: { confirmation: "Aggressive" }
    end
    assert_redirected_to project_path(@project)
    assert_match(/Its plan data was removed/, flash[:notice])
    assert_empty @project.cash_flows.reload

    get project_path(@project)
    assert_redirected_to new_project_cash_flow_path(@project)
    follow_redirect!
    assert_response :success
    assert_select "h1", text: "Create your first cash flow"

    # The plan was wiped with the last cash flow, so the new first flow starts the wizard.
    get new_project_cash_flow_path(@project)
    assert_select "h1", text: "Create your first cash flow"
    assert_match(/next you'll import/, response.body)
    post project_cash_flows_path(@project), params: { cash_flow: { name: "Again", forecast_stance: "balanced" } }
    flow = CashFlow.where(project_id: @project.id).sole
    assert flow.default?
    assert_redirected_to setup_project_cash_flow_path(@project, flow, step: "workbook")
    get project_cash_flow_path(@project, flow)
    assert_response :success
    assert_select "section#get-started", minimum: 1
    assert_select "section#cash-by-month", count: 1
  end

  test "a cash flow view scopes the project details, Summary, PDF and CSV" do
    sign_in_as @admin
    aggressive = add_flow

    get project_cash_flow_path(@project, aggressive)
    assert_response :success
    assert_select "h1", text: "Cash flow"
    assert_select "section#cash-by-month", count: 1
    assert_select "p", text: /Aggressive · Aggressive cash flow/
    assert_select "a[href=?]", summary_project_cash_flow_path(@project, aggressive), text: "Open Summary"
    assert_select "a[href=?]", summary_project_cash_flow_path(@project, aggressive), text: "Summary"
    assert_select "button[aria-label='Reports menu']", text: "Reporting"
    assert_select "[data-project-menu] [data-project-reporting-menu] a[href=?]",
                  reporting_report_project_path(@project, "cash_flow"), minimum: 1,
                  message: "the Cash flow report lives under the Reporting menu now"
    assert_select "a[href=?]", document_project_cash_flow_path(@project, aggressive, format: :csv), count: 0,
                  message: "the CSV menu button is hidden for now; the CSV endpoint still works"
    assert_select "a[href=?]", project_path(@project), minimum: 1, message: "back to the cash flow list"

    get summary_project_cash_flow_path(@project, aggressive)
    assert_response :success
    assert_match(/Aggressive cash flow \(Aggressive\)/, response.body)
    assert_select "a[href=?]", summary_project_cash_flow_path(@project, aggressive, side: "baseline")
    assert_select "a[href=?]", project_cash_flow_path(@project, aggressive), minimum: 1

    get document_project_cash_flow_path(@project, aggressive, format: :pdf)
    assert_response :success
    assert_equal "application/pdf", response.media_type

    get document_project_cash_flow_path(@project, aggressive, format: :csv)
    assert_response :success
    assert_equal "text/csv", response.media_type

    result = CashFlowForecast.new(@project.reload).call
    assert_equal 100_000_00, ProjectForecast.for(@project, result: result, side: :forecast,
                                                          cash_flow: aggressive).projected_cents
    assert_equal 102_500_00, ProjectForecast.for(@project, result: result, side: :forecast).projected_cents
  end

  test "the percentage toggle stays inside a cash flow's Summary" do
    sign_in_as @admin

    get summary_project_cash_flow_path(@project, default_flow, side: "baseline", cells: "percent")
    assert_response :success
    assert_select "#summary-cell-#{@trade.id}-2027-01-01", text: /50%/
    assert_select "[data-controller='inline-cell']", minimum: 1
    assert_select "input[name='mode'][value='percent']", minimum: 1
    assert_select "a[href=?]", summary_project_cash_flow_path(@project, default_flow, side: "baseline", cells: "amount"),
                  text: "Amounts"
    assert_select "a[href=?]", summary_project_cash_flow_path(@project, default_flow, cells: "percent"),
                  text: "Forecast"
  end

  test "the old project landing path redirects to the cash flow control overview" do
    sign_in_as @admin

    get project_path(@project)

    assert_redirected_to overview_project_path(@project)
  end

  test "actions started inside a cash flow view return to that cash flow view" do
    sign_in_as @admin
    aggressive = add_flow
    get project_cash_flow_path(@project, aggressive)

    discipline = @project.trade_disciplines.find_by!(code: "fit-out")
    post project_trades_path(@project), params: {
      trade: { trade_discipline_id: discipline.id, name: "Glazing", starts_on: "2027-01-04",
               finishes_on: "2027-03-31", amount: "10,000", spread: "even" }
    }
    assert_redirected_to project_cash_flow_path(@project, aggressive)

    post project_delays_path(@project), params: {
      project_delay: { kind: "weather", label: "Rain", starts_on: "2027-02-01",
                       finishes_on: "2027-02-05", days_lost: 3, scope: "project", method: "stretch" }
    }
    assert_redirected_to project_cash_flow_path(@project, aggressive, open: "delays", anchor: "delays")

    post project_variations_path(@project), params: {
      project_variation: { description: "Extra glazing", amount: "5,000", starts_on: "2027-03-01",
                           finishes_on: "2027-04-30", effect: "hold_pc" }
    }
    assert_redirected_to project_cash_flow_path(@project, aggressive, open: "variations",
                                                anchor: "variations")

    get project_trade_path(@project, @project.trades.find_by!(name: "Glazing"))
    assert_response :success
    assert_select "a[href=?]", project_cash_flow_path(@project, aggressive), minimum: 1,
                  message: "back to the open cash flow"
  end

  test "inline Summary edits in a cash flow stay in that cash flow's Summary" do
    sign_in_as @admin
    aggressive = add_flow
    get summary_project_cash_flow_path(@project, aggressive, side: "baseline")

    patch adjust_month_project_trade_path(@project, @trade),
          params: { month: "2027-01-01", amount: "60,000", cash_flow_id: aggressive.id }

    assert_redirected_to summary_project_cash_flow_path(@project, aggressive, side: "baseline")
    assert_equal 100_000_00, @trade.reload.total_cents, "the increase is balanced within the trade total"
    assert_equal 40_000_00, @trade.trade_costs.joins(:project_period)
                                      .where(project_periods: { starts_on: Date.new(2027, 2, 1) })
                                      .sum(:amount_cents), "the other month takes the reduction"
  end

  def small_rows
    jan = Date.new(2027, 1, 1)
    feb = Date.new(2027, 2, 1)
    [
      [ "", "ID", "ITEM", "AMOUNT", jan, feb ],
      [ "", "", "Structure", nil, nil, nil ],
      [ "", "1", "Formwork", 100_000.0, 60_000.0, 40_000.0 ],
      [ "", "", "Total Contract Works", 100_000.0, nil, nil ]
    ]
  end

  def import_workbook_into_setup(project, flow)
    TradeStructureImporter.stub(:from_xlsx, ->(_path, project: project) {
      importer = TradeStructureImporter.new(project: project)
      importer.import(small_rows)
      importer
    }) do
      post import_project_path(project), params: {
        setup_cash_flow_id: flow.id, setup_step: "workbook",
        workbook: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "text/plain",
                                               original_filename: "cashflow.xlsx")
      }
    end
  end

  test "a new project starts with no cash flows and creating the first starts the setup wizard" do
    sign_in_as @admin
    fresh = @org.projects.create!(name: "Fresh #{SecureRandom.hex(3)}", currency: "AUD")

    get project_path(fresh)
    assert_redirected_to new_project_cash_flow_path(fresh)
    follow_redirect!
    assert_response :success
    assert_select "h1", text: "Create your first cash flow"

    get new_project_cash_flow_path(fresh)
    assert_response :success
    assert_select "h1", text: "Create your first cash flow"

    assert_difference -> { CashFlow.count }, 1 do
      post project_cash_flows_path(fresh), params: { cash_flow: { name: "Base", forecast_stance: "balanced" } }
    end
    flow = fresh.cash_flows.sole
    assert flow.default?
    assert_redirected_to setup_project_cash_flow_path(fresh, flow, step: "workbook")

    follow_redirect!
    assert_response :success
    assert_select "h1", text: /Set up Base/
    assert_select "form[action=?]", import_project_path(fresh)
    assert_select "input[type=file][name='workbook']"
    assert_select "input[type=hidden][name='setup_step'][value='workbook']"
    assert_select "a[href=?]", setup_project_cash_flow_path(fresh, flow, step: "schedule")
    # The upload form shows a working bar and locks its button while it uploads/imports.
    assert_select "form[data-controller~='import-progress'][data-action*='submit->import-progress#submit']"
    assert_select "form[data-controller~='file-submit']"
    assert_select "[data-import-progress-target='panel'][role='status']", count: 1
    assert_select "[data-import-progress-target='panel'] [role='progressbar']"
    assert_select "input[type=submit][data-import-progress-target='submit']"
    assert_select "input[type=file][name='workbook'][data-file-submit-target='input']"
    assert_select "label[for='file_workbook']", text: /Choose workbook file/
    assert_select "[data-file-submit-target='filename']", text: "No file chosen"

    get setup_project_cash_flow_path(fresh, flow, step: "schedule")
    assert_response :success
    assert_select "form[data-controller~='import-progress'][data-action*='submit->import-progress#submit']"
    assert_select "[data-import-progress-target='panel'] [role='progressbar']"
    assert_select "input[type=submit][value='Import schedule'][data-import-progress-target='submit']"
    assert_select "input[type=file][name='programme'][data-file-submit-target='input']"
    assert_select "label[for='file_programme']", text: /Choose schedule file/
    assert_select "[data-file-submit-target='filename']", text: "No file chosen"
  end

  test "the setup wizard imports the trade list + budget workbook then the project schedule" do
    sign_in_as @admin
    fresh = @org.projects.create!(name: "Wizard #{SecureRandom.hex(3)}", currency: "AUD")
    post project_cash_flows_path(fresh), params: { cash_flow: { name: "Base", forecast_stance: "balanced" } }
    flow = fresh.cash_flows.sole

    import_workbook_into_setup(fresh, flow)
    assert_redirected_to setup_project_cash_flow_path(fresh, flow, step: "schedule")
    assert_equal 1, fresh.trades.count

    get setup_project_cash_flow_path(fresh, flow, step: "schedule")
    assert_response :success
    assert_select "input[type=file][name='programme']"
    assert_select "li", text: /2\. Trades & budget complete/
    assert_select "p", text: /Step 2 complete — trades & budget imported/
    assert_select "span", text: "Step 3 of 3"

    post import_project_path(fresh), params: {
      setup_cash_flow_id: flow.id, setup_step: "schedule",
      programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"), "text/xml",
                                             original_filename: "programme.xml")
    }
    assert_redirected_to summary_project_cash_flow_path(fresh, flow)
    assert_equal 5, fresh.activities.count

    get project_cash_flow_path(fresh, flow)
    assert_response :success
    refute_match(/Get this cash flow started/, response.body)
    assert_select "section#get-started", count: 0
  end

  test "setup steps can be skipped and the empty cash flow view keeps prompting" do
    sign_in_as @admin
    fresh = @org.projects.create!(name: "Skip #{SecureRandom.hex(3)}", currency: "AUD")
    post project_cash_flows_path(fresh), params: { cash_flow: { name: "Base", forecast_stance: "balanced" } }
    flow = fresh.cash_flows.sole

    get setup_project_cash_flow_path(fresh, flow, step: "workbook")
    assert_select "a[href=?]", setup_project_cash_flow_path(fresh, flow, step: "schedule"),
                  text: /Skip for now/
    get setup_project_cash_flow_path(fresh, flow, step: "schedule")
    assert_select "a[href=?]", project_cash_flow_path(fresh, flow), text: /Skip for now/

    get project_cash_flow_path(fresh, flow)
    assert_response :success
    assert_select "section#get-started"
    assert_select "section#get-started a[href=?]", setup_project_cash_flow_path(fresh, flow, step: "workbook")
    assert_select "section#get-started a[href=?]", setup_project_cash_flow_path(fresh, flow, step: "schedule")
  end

  test "a wrong or missing file in a setup step returns to that step with a message" do
    sign_in_as @admin
    fresh = @org.projects.create!(name: "Bad file #{SecureRandom.hex(3)}", currency: "AUD")
    post project_cash_flows_path(fresh), params: { cash_flow: { name: "Base", forecast_stance: "balanced" } }
    flow = fresh.cash_flows.sole

    post import_project_path(fresh), params: {
      setup_cash_flow_id: flow.id, setup_step: "workbook",
      workbook: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "text/plain",
                                             original_filename: "notes.txt")
    }
    assert_redirected_to setup_project_cash_flow_path(fresh, flow, step: "workbook")
    assert_match(/cash flow workbook has to be the \.xlsx/, flash[:alert])
    assert_equal 0, fresh.trades.count

    post import_project_path(fresh), params: { setup_cash_flow_id: flow.id, setup_step: "schedule" }
    assert_redirected_to setup_project_cash_flow_path(fresh, flow, step: "schedule")
    assert_match(/Choose the file for this step/, flash[:alert])
  end

  test "a later cash flow on a project with a plan skips the wizard" do
    sign_in_as @admin
    get project_cash_flow_path(@project, default_flow)

    post project_cash_flows_path(@project), params: { cash_flow: { name: "Conservative", forecast_stance: "conservative" } }
    flow = @project.cash_flows.find_by!(name: "Conservative")
    assert_redirected_to summary_project_cash_flow_path(@project, flow)
    assert_match(/created — Conservative/, flash[:notice])
  end

  test "a client sees the cash flow list read-only and cannot change it" do
    flow = add_flow
    client = @org.users.create!(username: "cf_client", email: "cf_client@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    client.project_memberships.create!(project: @project)
    @default_flow.cash_flow_shares.create!(user: client)
    flow.cash_flow_shares.create!(user: client)
    sign_in_as client

    second = @org.projects.create!(name: "Client list #{SecureRandom.hex(3)}", currency: "AUD")
    client.project_memberships.create!(project: second)
    get projects_path(open: @project.id)
    assert_response :success
    panel = css_select("#project-cash-flows-#{@project.id}").first
    assert_includes panel.text, "Balanced"
    assert_includes panel.text, "Aggressive"
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", new_project_cash_flow_path(@project), count: 0
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", edit_project_cash_flow_path(@project, flow), count: 0
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", confirm_destroy_project_cash_flow_path(@project, flow), count: 0
    assert_select "#project-cash-flows-#{@project.id} button", count: 0
    second.destroy

    get project_cash_flow_path(@project, flow)
    assert_response :success
    assert_select "a", text: "Add trade", count: 0
    assert_select "a", text: "Edit cash flow", count: 0

    assert_no_difference -> { CashFlow.count } do
      post project_cash_flows_path(@project), params: { cash_flow: { name: "Client flow", forecast_stance: "balanced" } }
    end
    assert_redirected_to project_path(@project)
    assert_match(/read-only/, flash[:alert])

    patch project_cash_flow_path(@project, flow), params: { cash_flow: { name: "Hacked" } }
    assert_redirected_to project_path(@project)
    patch make_default_project_cash_flow_path(@project, flow)
    assert_redirected_to project_path(@project)
    get confirm_destroy_project_cash_flow_path(@project, flow)
    assert_redirected_to project_path(@project)
    delete project_cash_flow_path(@project, flow), params: { confirmation: "Aggressive" }
    assert_redirected_to project_path(@project)
    assert_equal "Aggressive", flow.reload.name
    assert_not flow.default?
  end

  test "project settings no longer carry the stance fields" do
    sign_in_as @admin

    get edit_project_path(@project)
    assert_response :success
    assert_select "select[name='project[forecast_stance]']", count: 0
    assert_select "input[name='project[contingency_pct]']", count: 0
    assert_select "input[name='project[include_provisional_sums]']", count: 0
    assert_match(/cash flow/, response.body)
  end

  test "another organization's cash flow is not reachable" do
    sign_in_as @admin
    other = organizations(:globex).projects.create!(name: "Globex cash flows")
    flow = other.cash_flows.create!(name: "Balanced", forecast_stance: "balanced")

    patch project_cash_flow_path(other, flow), params: { cash_flow: { name: "Hacked" } }
    assert_response :not_found
  end
  test "an admin editing another user's cash flow is recorded as an admin override" do
    owner = organizations(:acme).users.find_by!(username: "member_user") rescue organizations(:acme).users.where.not(id: @admin.id).first
    flow = @project.cash_flows.create!(name: "Owned by member", forecast_stance: "balanced", owner: owner)
    sign_in_as @admin

    patch project_cash_flow_path(@project, flow), params: { cash_flow: { name: "Admin edited" } }

    event = AuditEvent.where(auditable: flow, kind: "updated").newest_first.first
    assert event
    assert_equal @admin.id, event.user_id
    assert event.metadata["admin_override"]
    assert_equal owner.id, event.metadata["owner_id"]
    assert_match(/admin override/i, event.description)
  end
end
