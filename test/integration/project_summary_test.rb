# frozen_string_literal: true

require "test_helper"

# The projects list reads a small stored summary per project instead of building a
# full forecast for every row: the summary is computed lazily, cleared whenever
# anything behind it changes, recomputed the next time the list needs it, and the
# list itself is paginated.
class ProjectSummaryTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    sign_in_as @admin
  end

  def make_project(name)
    Project.create!(organization: @org, name: name, client_name: "Sample Client", currency: "AUD",
                    working_days: [ 1, 2, 3, 4, 5 ], data_date: Date.new(2027, 1, 15))
  end

  def add_trade(project, name, cents, starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 4, 30))
    trade = project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: name, starts_on: starts_on, finishes_on: finishes_on
    )
    trade.set_cost!(amount_cents: cents, spread: "even")
    trade
  end

  def certificate_for(project, contract_total_cents:, assessed_cents: 10_000_00)
    project.payment_certificates.create!(
      number: 11, date_issued: Date.new(2027, 3, 10), reference_date: Date.new(2027, 2, 28),
      payment_due_on: Date.new(2027, 3, 21), claimed_cents: assessed_cents, assessed_cents: assessed_cents,
      previously_certified_cents: 0, assessed_to_date_cents: assessed_cents,
      contract_works_cents: contract_total_cents, variations_cents: 0, contract_total_cents: contract_total_cents,
      confirmed_at: Time.current
    )
  end

  test "the list computes and stores each project's summary from the real forecast" do
    project = make_project("Summary A")
    add_trade(project, "Formwork", 300_000_00)
    other = make_project("Summary B")
    add_trade(other, "Excavation", 120_000_00)

    get projects_path
    assert_response :success

    project.reload
    assert project.summary.present?
    assert project.summary_computed_at.present?

    result = CashFlowForecast.new(project).call
    forecast = ProjectForecast.for(project, result: result, side: :forecast)
    summary = project.summary
    assert_equal 1, summary["trades_count"]
    assert_equal 300_000_00, summary["baseline_total_cents"]
    assert_equal result.forecast_total_cents, summary["forecast_total_cents"]
    assert_equal forecast.committed_cents, summary["committed_cents"]
    assert_equal forecast.projected_cents, summary["projected_cents"]
    assert_equal "2027-01-04", summary["starts_on"]
    assert_equal "2027-04-30", summary["finishes_on"]
    assert_equal "", summary["stance_label"], "a project with no cash flow yet has no stance label"
    assert_match(/No cash flows yet/, response.body)

    assert_match(/\$300,000\.00/, response.body)
    assert_no_match(/Projected at completion/, response.body,
                    "projected at completion belongs to a cash flow, not the project row")
    assert_select "td", text: /1 trade/
  end

  test "a fresh summary is served without rebuilding the forecast" do
    make_project("Fresh A")
    make_project("Fresh B")
    get projects_path
    assert_response :success

    CashFlowForecast.stub(:new, ->(*) { raise "the list must not rebuild a fresh summary" }) do
      get projects_path
      assert_response :success
      assert_select ".project-name", text: "Fresh A"
      assert_match(/\$0\.00/, response.body)
    end
  end

  test "adding a trade clears the summary and the next list view recalculates it" do
    project = make_project("Trade changes")
    add_trade(project, "Formwork", 300_000_00)
    make_project("Second")
    get projects_path
    assert project.reload.summary.present?

    discipline = project.trade_disciplines.find_by!(code: "structure")
    post project_trades_path(project), params: {
      trade: { trade_discipline_id: discipline.id, name: "Excavation", starts_on: "2027-01-04",
               finishes_on: "2027-04-30", amount: "120,000", spread: "even" }
    }
    assert_redirected_to project_path(project)
    assert_equal({}, project.reload.summary, "the trade write clears the stored summary")
    assert_nil project.summary_computed_at

    get projects_path
    assert_response :success
    summary = project.reload.summary
    assert_equal 2, summary["trades_count"]
    assert_equal 420_000_00, summary["baseline_total_cents"]
    assert_equal CashFlowForecast.new(project).call.forecast_total_cents, summary["forecast_total_cents"]
  end

  test "a delay, a holiday and a manual activity link all clear the summary" do
    project = make_project("More changes")
    trade = add_trade(project, "Formwork", 300_000_00)
    make_project("Second")
    get projects_path
    assert project.reload.summary.present?

    post project_delays_path(project), params: {
      project_delay: { kind: "weather", label: "Rain", starts_on: "2027-02-01", finishes_on: "2027-02-28",
                       days_lost: 5, scope: "project", method: "stretch" }
    }
    assert_equal({}, project.reload.summary, "a delay clears the summary")

    get projects_path
    assert project.reload.summary.present?
    project.project_holidays.create!(occurs_on: Date.new(2027, 3, 15), name: "Show day")
    assert_equal({}, project.reload.summary, "a holiday clears the summary")

    get projects_path
    assert project.reload.summary.present?
    activity = project.activities.create!(source_uid: "1", name: "Formwork", starts_on: Date.new(2027, 2, 1),
                                          finishes_on: Date.new(2027, 2, 26), position: 0)
    trade.claim_manual_links!
    trade.activity_links.create!(activity: activity, origin: "manual")
    trade.apply_activity_dates!
    assert_equal({}, project.reload.summary, "a hand link (and the re-dated trade) clears the summary")

    get projects_path
    summary = project.reload.summary
    assert_equal "2027-02-01", summary["starts_on"], "the summary picks up the trade's new dates"
    assert_equal "2027-02-26", summary["finishes_on"]
  end

  test "a confirmed certificate clears the summary and the list shows the certificate-shaped numbers" do
    project = make_project("Cert changes")
    add_trade(project, "Formwork", 300_000_00)
    ensure_cash_flow(project)
    make_project("Second")
    get projects_path
    assert project.reload.summary.present?

    certificate_for(project, contract_total_cents: 320_000_00)
    assert_equal({}, project.reload.summary, "a certificate write clears the summary")

    get projects_path
    assert_response :success
    summary = project.reload.summary
    assert_equal 320_000_00, summary["forecast_total_cents"]
    assert_equal 320_000_00, summary["committed_cents"]
    assert_equal 328_000_00, summary["projected_cents"], "320,000 plus the 2.5% stance allowance"
    assert_match(/\$328,000\.00/, response.body)
  end

  test "changing the stance clears the summary and the list shows the new stance" do
    project = make_project("Stance changes")
    add_trade(project, "Formwork", 300_000_00)
    cash_flow = ensure_cash_flow(project)
    make_project("Second")
    get projects_path
    assert_equal "Balanced", project.reload.summary["stance_label"]

    patch project_cash_flow_path(project, cash_flow), params: {
      cash_flow: { name: "Conservative", forecast_stance: "conservative" }
    }
    assert_equal({}, project.reload.summary, "a cash flow change clears the summary")

    get projects_path
    summary = project.reload.summary
    assert_equal "Conservative", summary["stance_label"]
    assert_equal 315_000_00, summary["projected_cents"], "300,000 plus the 5% stance allowance"
  end

  test "a project with a broken summary falls back to computing it live" do
    project = make_project("Stale guard")
    add_trade(project, "Formwork", 300_000_00)
    make_project("Second")
    project.update_columns(summary: {}, summary_computed_at: nil)

    get projects_path
    assert_response :success
    assert_equal 300_000_00, project.reload.summary["baseline_total_cents"]
  end

  test "the projects list paginates fifteen to a page" do
    16.times { |index| make_project(format("Paged %02d", index)) }

    get projects_path
    assert_response :success
    assert_select "tbody button[aria-controls^='project-cash-flows-']", count: 15
    assert_match(/Showing 1–15 of 16 projects/, response.body)
    assert_select "a", text: "Next →"

    get projects_path, params: { projects_page: 2 }
    assert_response :success
    assert_select "tbody button[aria-controls^='project-cash-flows-']", count: 1
    assert_match(/Showing 16–16 of 16 projects/, response.body)
    assert_select ".project-name", text: "Paged 15"
    assert_select "a", text: "Paged 00", count: 0
  end
end
