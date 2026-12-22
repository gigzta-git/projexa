# frozen_string_literal: true

require "test_helper"
require "csv"

# The whole calculation chain exercised the way a person uses it: workbook import,
# delays, a payment certificate (draft -> confirm -> remove), trading dates changed
# through the form, the working calendar changed, and a programme import — with every
# step checked against the CSV's own monthly numbers.
class CashFlowCalculationsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    sign_in_as @admin
  end

  def create_project(name)
    post projects_path, params: { project: { name: name, client_name: "Sample Client", currency: "AUD",
                                             data_date: "2027-01-15", working_days: %w[1 2 3 4 5] } }
    Project.find_by!(name: name)
  end

  # Three Structure trades, $200k / $300k / $100k spread evenly over Jan-Apr 2027
  # ($150k a month in total, $600k in all).
  def workbook_rows
    months = [ Date.new(2027, 1, 1), Date.new(2027, 2, 1), Date.new(2027, 3, 1), Date.new(2027, 4, 1) ]
    [
      [ "", "ID", "ITEM", "AMOUNT", *months ],
      [ "", "", "Structure", nil, nil, nil, nil, nil ],
      [ "", "1", "Excavation", 200_000.0, 50_000.0, 50_000.0, 50_000.0, 50_000.0 ],
      [ "", "2", "Formwork", 300_000.0, 75_000.0, 75_000.0, 75_000.0, 75_000.0 ],
      [ "", "3", "Piling and Shotcrete", 100_000.0, 25_000.0, 25_000.0, 25_000.0, 25_000.0 ]
    ]
  end

  def import_workbook(project)
    rows = workbook_rows
    TradeStructureImporter.stub(:from_xlsx, ->(_path, project:) {
      importer = TradeStructureImporter.new(project: project)
      importer.import(rows)
      importer
    }) do
      post import_project_path(project), params: {
        workbook: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "application/octet-stream",
                                               original_filename: "cashflow.xlsx")
      }
    end
  end

  def csv_rows(project)
    get cash_flow_project_path(project, format: :csv)
    assert_response :success
    CSV.parse(response.body, headers: true).map(&:to_h)
  end

  def month_row(rows, month)
    rows.find { |row| row["Month"] == month }
  end

  def total_row(rows)
    rows.find { |row| row["Month"] == "Total" }
  end

  def add_delay(project, starts_on:, finishes_on:, days_lost:, method: "stretch", scope: "project", label: "Rain")
    post project_delays_path(project), params: {
      project_delay: { kind: "weather", label: label, starts_on: starts_on, finishes_on: finishes_on,
                       days_lost: days_lost, scope: scope, method: method }
    }
  end

  def add_certificate_draft(project)
    text = File.read(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"))
    PaymentCertificateImporter.stub(:pdf_text, text) do
      post project_payment_certificates_path(project), params: {
        document: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"),
                                               "application/pdf",
                                               original_filename: "Kyabra St - Payment Schedule November 26.pdf")
      }
    end
    project.payment_certificates.latest_first.first
  end

  # --- The full journey -------------------------------------------------------

  test "import, delay, certificate draft, confirm, remove delay, remove certificate — every step on the CSV" do
    project = create_project("Journey #{SecureRandom.hex(3)}")

    # 1. Workbook import: $600k, $150k in each of Jan-Apr 2027.
    import_workbook(project)
    assert_redirected_to project_imports_path(project)
    assert_equal 60_000_000, project.reload.total_cents
    assert_equal 3, project.trades.count

    rows = csv_rows(project)
    assert_equal 4, rows.size - 1
    assert_equal "0", month_row(rows, "2027-01")["Change"]
    %w[2027-01 2027-02 2027-03 2027-04].each do |month|
      assert_equal "15000000", month_row(rows, month)["Baseline"]
      assert_equal "15000000", month_row(rows, month)["Forecast"]
    end
    assert_equal "60000000", total_row(rows)["Baseline"]
    assert_equal "60000000", total_row(rows)["Forecast"]
    assert_equal "0", total_row(rows)["Change"]
    assert_equal "60000000", total_row(rows)["Cumulative forecast"]
    assert_nil month_row(rows, "2027-05")

    # 2. A 5-day stretch delay in February: the money moves, the total does not.
    add_delay(project, starts_on: "2027-02-01", finishes_on: "2027-02-28", days_lost: 5)
    rows = csv_rows(project)
    assert_equal "60000000", total_row(rows)["Baseline"]
    assert_equal "60000000", total_row(rows)["Forecast"]
    assert_equal "0", total_row(rows)["Change"]
    assert_equal "60000000", total_row(rows)["Cumulative forecast"]
    forecast_sum = rows.reject { |row| row["Month"] == "Total" }.sum { |row| row["Forecast"].to_i }
    assert_equal 60_000_000, forecast_sum, "the monthly forecast still adds to the total"
    assert_operator month_row(rows, "2027-05")["Forecast"].to_i, :>, 0, "the stretch lands in May"
    assert_equal "0", month_row(rows, "2027-05")["Baseline"]
    %w[2027-01 2027-02 2027-03 2027-04].each do |month|
      assert_operator month_row(rows, month)["Forecast"].to_i, :<, 15_000_000, "#{month} is trimmed by its share"
    end
    forecast_after_delay = rows.to_h { |row| [ row["Month"], row["Forecast"].to_i ] }

    ensure_cash_flow(project)
    get overview_project_path(project)
    assert_response :success
    assert_select "[data-cash-flow-dashboard]", text: /5 days/
    assert_select "[data-cash-flow-dashboard]", text: /Why cash moved/

    # 3. Uploading a payment certificate is a draft: nothing changes yet.
    draft = add_certificate_draft(project)
    assert draft.draft?
    assert_redirected_to project_payment_certificate_path(project, draft)
    assert_match(/saved as a draft/, flash[:notice])
    assert_equal forecast_after_delay,
                 csv_rows(project).to_h { |row| [ row["Month"], (row["Forecast"] || "0").to_i ] }.reject { |k, _| k == "Cumulative forecast" }
                                        .slice(*forecast_after_delay.keys),
                 "a draft leaves the forecast exactly as it was"

    # 4. Confirming applies the certificate: total ties to the contract total; the
    #    certified cash is actual; the remainder follows the delayed future shape.
    post confirm_project_payment_certificate_path(project, draft)
    assert_redirected_to project_payment_certificate_path(project, draft)
    certificate = draft.reload
    assert certificate.confirmed?

    rows = csv_rows(project)
    assert_equal "7293516539", total_row(rows)["Forecast"]
    assert_equal "60000000", total_row(rows)["Baseline"]
    assert_equal "7293516539", total_row(rows)["Cumulative forecast"]
    assert_equal 7_293_516_539, rows.reject { |row| row["Month"] == "Total" }.sum { |row| row["Forecast"].to_i }

    assert_equal "1016583779", month_row(rows, "2026-10")["Forecast"], "certified before this claim is an opening actual"
    assert_equal "95716046", month_row(rows, "2026-12")["Forecast"], "this claim is payable in December"
    assert_equal "0", month_row(rows, "2026-10")["Baseline"]

    remainder = 7_293_516_539 - 1_112_299_825
    future_months = %w[2027-01 2027-02 2027-03 2027-04 2027-05]
    assert_equal remainder, future_months.sum { |month| month_row(rows, month)["Forecast"].to_i },
                 "the remaining contract value spreads over the months after payment"
    future_months.each do |month|
      assert_operator month_row(rows, month)["Forecast"].to_i, :>, 0, "#{month} carries part of the remainder"
    end

    get cash_flow_view_path(project)
    assert_response :success
    assert_select "a[href=?]", project_payment_certificates_path(project), text: "Payment certificates"
    assert_match(/\$72,935,165\.39/, response.body)

    # 5. Removing the delay re-shapes the remainder but keeps the certificate's total.
    delay = project.delays.sole
    delete project_delay_path(project, delay)
    assert_redirected_to cash_flow_view_path(project, open: "delays", anchor: "delays")
    rows = csv_rows(project)
    assert_equal "7293516539", total_row(rows)["Forecast"]
    assert_equal 7_293_516_539, rows.reject { |row| row["Month"] == "Total" }.sum { |row| row["Forecast"].to_i }
    assert_nil month_row(rows, "2027-05"), "without the delay the stretch tail is gone"
    %w[2027-01 2027-02 2027-03 2027-04].each do |month|
      assert_operator month_row(rows, month)["Forecast"].to_i, :>, 0
    end
    assert_equal remainder, %w[2027-01 2027-02 2027-03 2027-04].sum { |month| month_row(rows, month)["Forecast"].to_i }

    # 6. Removing the certificate puts the forecast back to the plan.
    delete project_payment_certificate_path(project, certificate)
    assert_redirected_to project_payment_certificates_path(project)
    rows = csv_rows(project)
    assert_equal "60000000", total_row(rows)["Forecast"]
    assert_equal "60000000", total_row(rows)["Baseline"]
    assert_equal 4, rows.size - 1, "the months are the plan's months again"
    assert_nil month_row(rows, "2026-10")
    assert_nil month_row(rows, "2026-12")
  end

  # --- Changing dates through the trade form ---------------------------------

  test "editing a trade's dates re-spreads its money, moves it out of the delay window and changes the forecast" do
    project = create_project("Date change #{SecureRandom.hex(3)}")
    import_workbook(project)
    add_delay(project, starts_on: "2027-02-01", finishes_on: "2027-02-28", days_lost: 5)

    before = csv_rows(project)
    assert_operator month_row(before, "2027-05")["Forecast"].to_i, :>, 0
    formwork = project.trades.find_by!(name: "Formwork")
    discipline = project.trade_disciplines.find_by!(code: "structure")
    assert_equal [ Date.new(2027, 1, 1), Date.new(2027, 4, 30) ], [ formwork.starts_on, formwork.finishes_on ]

    # Move Formwork to June-August, keeping the same $300,000, evenly spread.
    patch project_trade_path(project, formwork), params: {
      trade: { trade_discipline_id: discipline.id, name: "Formwork",
               starts_on: "2027-06-01", finishes_on: "2027-08-31", amount: "300,000", spread: "even" }
    }
    assert_redirected_to project_path(project)
    formwork.reload
    assert_equal [ Date.new(2027, 6, 1), Date.new(2027, 8, 31) ], [ formwork.starts_on, formwork.finishes_on ]
    assert_equal 300_000_00, formwork.total_cents
    assert_equal({ Date.new(2027, 6, 1) => 100_000_00, Date.new(2027, 7, 1) => 100_000_00,
                   Date.new(2027, 8, 1) => 100_000_00 },
                 formwork.trade_costs.joins(:project_period).order("project_periods.starts_on")
                        .pluck("project_periods.starts_on", :amount_cents).to_h)

    result = CashFlowForecast.new(project.reload).call
    assert_equal 60_000_000, result.baseline_total_cents
    assert_equal 60_000_000, result.forecast_total_cents
    formwork_row = result.rows.find { |row| row.trade.id == formwork.id }
    assert_equal 0, formwork_row.delay_days, "June-August is clear of the February delay"
    assert_equal formwork_row.baseline, formwork_row.forecast
    assert_equal 10, result.delay_days, "only the two January-April trades are still hit (5 + 5)"

    rows = csv_rows(project)
    assert_equal "60000000", total_row(rows)["Baseline"]
    assert_equal "60000000", total_row(rows)["Forecast"]
    %w[2027-01 2027-02 2027-03 2027-04].each do |month|
      assert_equal "7500000", month_row(rows, month)["Baseline"], "Excavation 50k + Piling 25k remain"
    end
    %w[2027-06 2027-07 2027-08].each do |month|
      assert_equal "10000000", month_row(rows, month)["Baseline"], "Formwork's re-spread months"
      assert_equal "10000000", month_row(rows, month)["Forecast"], "and it is not delayed"
    end
    assert_operator month_row(rows, "2027-05")["Forecast"].to_i, :>, 0, "the two delayed trades still tail into May"
  end

  test "editing a trade's dates without a new amount re-spreads its money and moves the end date" do
    project = create_project("Auto re-spread #{SecureRandom.hex(3)}")
    discipline = project.trade_disciplines.find_by!(code: "structure")
    trade = discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                      finishes_on: Date.new(2027, 4, 30))
    trade.set_cost!(amount_cents: 300_000_00, spread: "even")
    assert_equal Date.new(2027, 4, 30), project.reload.finishes_on

    # Extend the finish to June, no amount typed: Extend PC Date is the default.
    patch project_trade_path(project, trade), params: {
      trade: { trade_discipline_id: discipline.id, name: "Formwork",
               starts_on: "2027-01-04", finishes_on: "2027-06-30", spread: "even" }
    }
    assert_redirected_to project_path(project)
    trade.reload
    assert_equal [ Date.new(2027, 1, 4), Date.new(2027, 6, 30) ], [ trade.starts_on, trade.finishes_on ]
    assert_equal Date.new(2027, 6, 30), project.reload.finishes_on, "the project's end/PC date moves out"
    assert_equal 300_000_00, trade.total_cents
    monthly = trade.trade_costs.joins(:project_period).order("project_periods.starts_on")
                   .pluck("project_periods.starts_on", :amount_cents).to_h
    assert_equal [ Date.new(2027, 1, 1), Date.new(2027, 2, 1), Date.new(2027, 3, 1),
                   Date.new(2027, 4, 1), Date.new(2027, 5, 1), Date.new(2027, 6, 1) ], monthly.keys
    assert_equal [ 50_000_00 ] * 6, monthly.values

    rows = csv_rows(project)
    assert_equal "30000000", total_row(rows)["Baseline"]
    assert_equal "30000000", total_row(rows)["Forecast"]
    assert_equal "5000000", month_row(rows, "2027-06")["Baseline"]
    assert_equal "5000000", month_row(rows, "2027-06")["Forecast"]

    # Renaming it without touching dates leaves the money alone.
    patch project_trade_path(project, trade), params: {
      trade: { trade_discipline_id: discipline.id, name: "Formwork revised",
               starts_on: "2027-01-04", finishes_on: "2027-06-30" }
    }
    assert_equal 300_000_00, trade.reload.total_cents
    assert_equal 6, trade.trade_costs.count
  end

  test "a re-spread date edit keeps an S-curve trade's shape and an on-date trade's date" do
    project = create_project("Preserve spread #{SecureRandom.hex(3)}")
    discipline = project.trade_disciplines.find_by!(code: "structure")

    curved = discipline.trades.create!(name: "Curved", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 4, 30))
    curved.set_cost!(amount_cents: 300_000_00, spread: "s_curve")
    patch project_trade_path(project, curved), params: {
      trade: { trade_discipline_id: discipline.id, name: "Curved",
               starts_on: "2027-01-04", finishes_on: "2027-06-30", spread: "s_curve" }
    }
    curved.reload
    assert_equal "s_curve", curved.spread
    curved_amounts = curved.trade_costs.joins(:project_period).order("project_periods.starts_on")
                            .pluck("project_periods.starts_on", :amount_cents).to_h
    assert_equal 6, curved_amounts.size
    assert_equal 300_000_00, curved.total_cents
    assert_not_equal curved_amounts.values, [ 50_000_00 ] * 6, "an S-curve does not flatten to even"

    lump = discipline.trades.create!(name: "Lump", starts_on: Date.new(2027, 1, 4),
                                     finishes_on: Date.new(2027, 4, 30))
    lump.set_cost!(amount_cents: 45_000_00, spread: "on_date", occurs_on: Date.new(2027, 3, 15))
    patch project_trade_path(project, lump), params: {
      trade: { trade_discipline_id: discipline.id, name: "Lump",
               starts_on: "2027-01-04", finishes_on: "2027-06-30", spread: "on_date",
               occurs_on: "2027-03-15" }
    }
    lump.reload
    assert_equal "on_date", lump.spread
    assert_equal 45_000_00, lump.total_cents
    assert_equal 1, lump.trade_costs.count
    assert_equal Date.new(2027, 3, 15), lump.trade_costs.sole.occurs_on
  end

  test "changing the project's working days changes the delay arithmetic and the forecast" do
    project = create_project("Working days #{SecureRandom.hex(3)}")
    import_workbook(project)
    add_delay(project, starts_on: "2027-02-01", finishes_on: "2027-02-28", days_lost: 5)

    five_day = csv_rows(project)
    five_day_jan = month_row(five_day, "2027-01")["Forecast"].to_i
    five_day_may = month_row(five_day, "2027-05")["Forecast"].to_i

    patch project_path(project), params: {
      project: { name: project.name, client_name: "Sample Client", currency: "AUD", data_date: "2027-01-15",
                 working_days: %w[1 2 3 4 5 6] }
    }
    project.reload
    assert_equal [ 1, 2, 3, 4, 5, 6 ], project.working_days

    six_day = csv_rows(project)
    six_day_jan = month_row(six_day, "2027-01")["Forecast"].to_i
    six_day_may = month_row(six_day, "2027-05")["Forecast"].to_i

    assert_equal "60000000", total_row(six_day)["Forecast"], "a calendar change never changes the total"
    assert_equal "60000000", total_row(six_day)["Baseline"]
    # A six-day week has more working days, so 5 days is a smaller share of each trade:
    # less is pulled from January and less lands in May.
    assert_operator six_day_jan, :>, five_day_jan
    assert_operator six_day_may, :<, five_day_may
    assert_operator six_day_may, :>, 0
  end

  # --- Programme import changes the dates the delays measure against ---------

  test "a programme import re-dates the trades, which changes whether the delay window reaches them" do
    project = create_project("Programme change #{SecureRandom.hex(3)}")
    import_workbook(project)
    add_delay(project, starts_on: "2027-02-01", finishes_on: "2027-02-28", days_lost: 5)

    before = CashFlowForecast.new(project.reload).call
    assert_equal 15, before.delay_days, "all three trades start in January-April and overlap February"
    assert_equal 60_000_000, before.forecast_total_cents
    assert_operator before.forecast_by_month[Date.new(2027, 5, 1)].to_i, :>, 0

    # The programme (June-September 2026) moves the trades clear of the February 2027 window.
    post import_project_path(project), params: {
      programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"),
                                              "text/xml", original_filename: "programme.xml")
    }
    assert_redirected_to project_imports_path(project)
    project.reload
    assert project.trades.all?(&:programme_dated?), "every workbook trade matched a programme activity"

    # The programme's dates are now the trades' dates:
    #   Excavation  7 Sep 2026 - 29 Jan 2027
    #   Piling      18 Jun 2026 - 4 Sep 2026
    #   Formwork    25 Feb 2027 - 31 May 2027 (exact match: a one-word trade never matches by containment)
    excavation = project.trades.find_by!(name: "Excavation")
    piling = project.trades.find_by!(name: "Piling and Shotcrete")
    formwork = project.trades.find_by!(name: "Formwork")
    assert_equal [ Date.new(2026, 9, 7), Date.new(2027, 1, 29) ], [ excavation.starts_on, excavation.finishes_on ]
    assert_equal [ Date.new(2026, 6, 18), Date.new(2026, 9, 4) ], [ piling.starts_on, piling.finishes_on ]
    assert_equal [ Date.new(2027, 2, 25), Date.new(2027, 5, 31) ], [ formwork.starts_on, formwork.finishes_on ]

    after = CashFlowForecast.new(project.reload).call
    assert_equal 5, after.delay_days, "only Formwork still overlaps the February 2027 delay window"
    assert_equal after.baseline_total_cents, after.forecast_total_cents
    assert_equal 60_000_000, after.forecast_total_cents
    assert_not_equal after.baseline_by_month, after.forecast_by_month, "Formwork's money is stretched into June 2027"
    assert_operator after.forecast_by_month[Date.new(2027, 6, 1)].to_i, :>, 0
    rows = csv_rows(project)
    assert_equal "60000000", total_row(rows)["Forecast"]
    assert_equal 60_000_000, rows.reject { |row| row["Month"] == "Total" }.sum { |row| row["Forecast"].to_i }

    # A delay over the new programme span hits the two 2026 trades, not Formwork.
    add_delay(project, starts_on: "2026-06-01", finishes_on: "2026-09-30", days_lost: 3, label: "June rain")
    covered = CashFlowForecast.new(project.reload).call
    assert_equal 11, covered.delay_days, "3 days on Excavation, 3 on Piling, 5 on Formwork"
    assert_equal 60_000_000, covered.baseline_total_cents
    assert_equal 60_000_000, covered.forecast_total_cents
    assert_operator covered.forecast_by_month[Date.new(2026, 9, 1)].to_i, :>, 0, "Piling's stretch lands in Sep 2026"
    assert_operator covered.forecast_by_month[Date.new(2027, 2, 1)].to_i, :>, 0, "Excavation's stretch lands in Feb 2027"
    assert_equal covered.baseline_total_cents, covered.forecast_total_cents

    rows = csv_rows(project)
    assert_equal "60000000", total_row(rows)["Forecast"]
    assert_equal "60000000", total_row(rows)["Baseline"]
    assert_equal 60_000_000, rows.reject { |row| row["Month"] == "Total" }.sum { |row| row["Forecast"].to_i }
  end
end
