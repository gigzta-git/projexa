# frozen_string_literal: true

require "test_helper"

# What the two initial imports do to the numbers and the dates: the workbook's money
# lands month by month exactly as the sheet states, and the programme's activities
# become each trade's span — without double counting, without touching hand-curated
# trades, and with re-imports refreshing rather than accumulating.
class CalculationImportTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Import calc #{SecureRandom.hex(3)}",
                               currency: "AUD", working_days: [ 1, 2, 3, 4, 5 ])
    @structure = @project.trade_disciplines.find_by!(code: "structure")
  end

  # --- Trade structure (workbook) ---------------------------------------------

  def workbook_rows(concrete_months: [ 1_000.00, 1_000.55, 999.45 ])
    jan = Date.new(2027, 1, 1)
    feb = Date.new(2027, 2, 1)
    mar = Date.new(2027, 3, 1)
    [
      [ "", "", "", "", nil, nil, nil ],
      [ "", "ID", "ITEM", "AMOUNT", jan, feb, mar ],
      [ "", "1", "Preliminaries", 1_000.0, 400.0, 300.0, 300.0 ],
      [ "", "", "SP1 FEES", 150.0, 150.0, nil, nil ],
      [ "", "", "Structure", nil, nil, nil, nil ],
      [ "", "3", "Concrete Works", 3_000.0, *concrete_months ],
      [ "", "4", "Formwork / Jump form", 600.0, 200.01, 199.99, 200.00 ],
      [ "", "5", "Allowance", 500.0, nil, nil, nil ],
      [ "", "", "CONSTRUCTION COSTS", 4_750.0, nil, nil, nil ],
      [ "", "65", "Margin", 450.0, 150.0, 150.0, 150.0 ],
      [ "", "66", "Agreed Value Management Items", -100.0, -100.0, nil, nil ],
      [ "", "", "Total Contract Works", 5_100.0, nil, nil, nil ],
      [ "", "", "PCG Reporting Version", nil, nil, nil, nil ],
      [ "", "1", "WUC", 999.0, 1.0, 1.0, 1.0 ]
    ]
  end

  def import_workbook(rows = workbook_rows)
    importer = TradeStructureImporter.new(project: @project)
    importer.import(rows)
    importer
  end

  test "workbook import lands each trade's money in its months, to the cent, and totals add up" do
    import_workbook

    concrete = @project.trades.find_by!(name: "Concrete Works")
    assert_equal [ 100_000, 100_055, 99_945 ], concrete.trade_costs.order(:id).map(&:amount_cents)
    assert_equal 300_000, concrete.total_cents

    formwork = @project.trades.find_by!(name: "Formwork / Jump form")
    assert_equal [ 20_001, 19_999, 20_000 ], formwork.trade_costs.order(:id).map(&:amount_cents)
    assert_equal 60_000, formwork.total_cents

    prelims = @project.trade_disciplines.find_by!(name: "Preliminaries")
    assert_equal 1_150_00, prelims.total_cents, "Preliminaries + SP1 FEES"
    assert_equal "preliminaries", prelims.section

    commercial = @project.trade_disciplines.find_by!(name: "Commercial")
    assert_equal 350_00, commercial.total_cents, "Margin 450 less the 100 credit"
    assert_equal "commercial", commercial.section

    assert_equal 510_000, @project.total_cents, "the sheet's leaf rows only — no subtotals, no WUC"

    # Month totals equal the sum of the trades' rows in each month.
    expected_by_month = {
      Date.new(2027, 1, 1) => 40_000 + 15_000 + 100_000 + 20_001 + 15_000 - 10_000,
      Date.new(2027, 2, 1) => 30_000 + 100_055 + 19_999 + 15_000,
      Date.new(2027, 3, 1) => 30_000 + 99_945 + 20_000 + 15_000
    }
    result = CashFlowForecast.new(@project.reload).call
    expected_by_month.each do |month, cents|
      assert_equal cents, result.baseline_by_month[month], "month #{month.strftime('%b %Y')}"
    end
    assert_equal expected_by_month.values.sum, result.baseline_total_cents
  end

  test "workbook import skips the total-only row, the subtotals and everything after the stop row" do
    importer = import_workbook

    names = @project.trades.pluck(:name)
    assert_includes names, "Concrete Works"
    assert_not_includes names, "Allowance", "a total with no monthly spread carries no money"
    assert_not_includes names, "CONSTRUCTION COSTS"
    assert_not_includes names, "Total Contract Works"
    assert_not_includes names, "WUC", "rows after PCG Reporting Version are another block"
    assert_equal 1, importer.result.skipped
    assert_equal 6, importer.result.trades
    assert_equal 6, @project.trades.count, "no trade is imported twice"
  end

  test "workbook import gives undated trades the months their money falls in" do
    import_workbook

    concrete = @project.trades.find_by!(name: "Concrete Works")
    assert_equal Date.new(2027, 1, 1), concrete.starts_on
    assert_equal Date.new(2027, 3, 31), concrete.finishes_on
    assert_equal Date.new(2027, 1, 1), @project.trades.find_by!(name: "SP1 FEES").starts_on
    assert_equal Date.new(2027, 1, 31), @project.trades.find_by!(name: "SP1 FEES").finishes_on
  end

  test "workbook import keeps dates it is given, and a re-import keeps dates already set from a programme" do
    dates = { "Concrete Works" => [ Date.new(2027, 4, 5), Date.new(2027, 8, 27) ] }
    TradeStructureImporter.new(project: @project, dates: dates).import(workbook_rows)
    concrete = @project.trades.find_by!(name: "Concrete Works")
    assert_equal [ Date.new(2027, 4, 5), Date.new(2027, 8, 27) ], [ concrete.starts_on, concrete.finishes_on ]

    # A second workbook import must not overwrite dates that are already set.
    import_workbook
    assert_equal [ Date.new(2027, 4, 5), Date.new(2027, 8, 27) ],
                 [ concrete.reload.starts_on, concrete.finishes_on ]
    assert_equal 300_000, concrete.total_cents
  end

  test "re-importing a workbook refreshes the money without doubling it and leaves client trades alone" do
    import_workbook
    client_trade = @structure.trades.create!(name: "Client added", starts_on: Date.new(2027, 2, 1),
                                             finishes_on: Date.new(2027, 2, 28))
    client_trade.set_cost!(amount_cents: 12_345_00, spread: "even")
    assert_equal 1_744_500, @project.reload.total_cents, "the imported 5,100 plus the client's 12,345"

    import_workbook(workbook_rows(concrete_months: [ 2_000.00, 2_000.00, 2_000.00 ]))

    assert_equal 6_000_00, @project.reload.trades.find_by!(name: "Concrete Works").total_cents
    assert_equal 1, @project.trades.where(name: "Concrete Works").count
    assert_equal 12_345_00, @project.reload.trades.find_by!(name: "Client added").total_cents
    assert_equal 1, @project.trade_disciplines.where(name: "Structure").count, "disciplines are reused, not duplicated"
  end

  test "imported trades and costs are marked imported, with their sheet codes" do
    import_workbook

    concrete = @project.trades.find_by!(name: "Concrete Works")
    assert_equal "imported", concrete.origin
    assert_equal "concrete-works", concrete.code
    assert_equal [ "imported" ], concrete.trade_costs.map(&:origin).uniq
    assert_equal "AUD", @project.money_currency
  end

  test "a workbook with no header or no month columns imports nothing" do
    empty = TradeStructureImporter.new(project: @project)
    empty.import([ [ "nothing", "here" ] ])
    assert_equal 0, empty.result.trades
    assert_equal 0, @project.trades.count

    header_only = TradeStructureImporter.new(project: @project)
    header_only.import([ [ "", "ITEM", "AMOUNT" ] ])
    assert_equal 0, header_only.result.trades
  end

  # --- Programme import --------------------------------------------------------

  def activity(uid, name, starts_on, finishes_on, summary: false, position: 0)
    { uid: uid, name: name, level: 1, starts_on: starts_on, finishes_on: finishes_on,
      duration_days: nil, percent_complete: 0, milestone: false, summary: summary, position: position }
  end

  def import_programme(rows)
    ProgrammeImport.new(project: @project, format: :existing).import_rows(rows)
  end

  test "programme activities set each trade's span from the activities that match it" do
    alpha = @structure.trades.create!(name: "Alpha", starts_on: Date.new(2026, 12, 1), finishes_on: Date.new(2026, 12, 31))
    beta = @structure.trades.create!(name: "Beta Works", starts_on: Date.new(2026, 12, 1), finishes_on: Date.new(2026, 12, 31))
    gamma = @structure.trades.create!(name: "Gamma Subcontractor", activity_pattern: "gamma, cabinetry",
                                      starts_on: Date.new(2026, 12, 1), finishes_on: Date.new(2026, 12, 31))
    delta = @structure.trades.create!(name: "Delta Install", starts_on: Date.new(2026, 12, 1), finishes_on: Date.new(2026, 12, 31))

    rows = [
      activity("1", "Alpha", Date.new(2027, 1, 5), Date.new(2027, 1, 20), position: 0),
      activity("2", "Alpha Works", Date.new(2027, 2, 1), Date.new(2027, 2, 28), position: 1),
      activity("3", "Beta Works Package", Date.new(2026, 12, 15), Date.new(2027, 1, 10), position: 2),
      activity("4", "Beta Works", Date.new(2027, 3, 1), Date.new(2027, 3, 31), summary: true, position: 3),
      activity("5", "Gamma Fitout", Date.new(2027, 2, 1), Date.new(2027, 2, 28), position: 4),
      activity("6", "Cabinetry Install", Date.new(2027, 2, 15), Date.new(2027, 3, 15), position: 5)
    ]
    result = import_programme(rows)

    assert_equal 6, result.activities
    assert_equal 4, result.links, "Alpha 1, Beta 1, Gamma 2"
    assert_equal 3, result.dated_trades

    assert_equal [ Date.new(2027, 1, 5), Date.new(2027, 1, 20) ], [ alpha.reload.starts_on, alpha.finishes_on ],
                 "a one-word trade matches its exact name only, never by containment"
    assert_equal [ Date.new(2026, 12, 15), Date.new(2027, 1, 10) ], [ beta.reload.starts_on, beta.finishes_on ],
                 "summary rows are ignored (they would have stretched Beta into March)"
    assert_equal [ Date.new(2027, 2, 1), Date.new(2027, 3, 15) ], [ gamma.reload.starts_on, gamma.finishes_on ],
                 "the trade's span is the earliest start to the latest finish of its activities"
    assert_equal 2, gamma.activities.count
    assert_equal 1, beta.activities.count
    assert_equal [ Date.new(2026, 12, 1), Date.new(2026, 12, 31) ], [ delta.reload.starts_on, delta.finishes_on ],
                 "a trade with no matching activity keeps the dates it had"
    assert_not delta.programme_dated?
  end

  test "re-importing a programme refreshes activities by id and re-dates the trades" do
    alpha = @structure.trades.create!(name: "Alpha")
    rows = [ activity("1", "Alpha", Date.new(2027, 1, 5), Date.new(2027, 1, 20), position: 0) ]
    import_programme(rows)
    assert_equal Date.new(2027, 1, 5), alpha.reload.starts_on

    changed = [ activity("1", "Alpha", Date.new(2027, 2, 2), Date.new(2027, 2, 20), position: 0) ]
    result = import_programme(changed)

    assert_equal 1, result.activities
    assert_equal 1, @project.activities.count, "the same programme task refreshes instead of duplicating"
    assert_equal [ Date.new(2027, 2, 2), Date.new(2027, 2, 20) ], [ alpha.reload.starts_on, alpha.finishes_on ]
    assert_equal 1, alpha.activities.count
  end

  test "changing a match pattern re-matches that trade only and clears its stale links" do
    alpha = @structure.trades.create!(name: "Alpha")
    gamma = @structure.trades.create!(name: "Gamma Subcontractor", activity_pattern: "gamma, cabinetry")
    rows = [
      activity("1", "Alpha", Date.new(2027, 1, 5), Date.new(2027, 1, 20), position: 0),
      activity("5", "Gamma Fitout", Date.new(2027, 2, 1), Date.new(2027, 2, 28), position: 1),
      activity("6", "Cabinetry Install", Date.new(2027, 2, 15), Date.new(2027, 3, 15), position: 2)
    ]
    import_programme(rows)
    assert_equal 2, gamma.activities.count

    gamma.update!(activity_pattern: "fitout")
    matched = ProgrammeImport.rematch_trade(gamma.reload)

    assert_equal 1, matched
    assert_equal [ "Gamma Fitout" ], gamma.reload.activities.pluck(:name)
    assert_equal [ Date.new(2027, 2, 1), Date.new(2027, 2, 28) ], [ gamma.starts_on, gamma.finishes_on ]
    assert_equal 1, alpha.reload.activities.count, "another trade's links are untouched"
  end

  test "rematching a trade with no matching activity clears its imported links but keeps its dates" do
    gamma = @structure.trades.create!(name: "Gamma Subcontractor", activity_pattern: "gamma")
    import_programme([ activity("5", "Gamma Fitout", Date.new(2027, 2, 1), Date.new(2027, 2, 28), position: 0) ])
    assert_equal 1, gamma.reload.activities.count

    gamma.update!(activity_pattern: "no-such-phrase")
    matched = ProgrammeImport.rematch_trade(gamma.reload)

    assert_equal 0, matched
    assert_equal 0, gamma.reload.activities.count
    assert_equal [ Date.new(2027, 2, 1), Date.new(2027, 2, 28) ], [ gamma.starts_on, gamma.finishes_on ],
                 "the dates it already has stay until something else dates it"
  end

  test "a hand-linked trade is never re-linked or re-dated by an import" do
    alpha = @structure.trades.create!(name: "Alpha", starts_on: Date.new(2027, 1, 5), finishes_on: Date.new(2027, 1, 20))
    import_programme([ activity("1", "Alpha", Date.new(2027, 1, 5), Date.new(2027, 1, 20), position: 0) ])
    alpha.claim_manual_links!
    assert alpha.reload.manually_linked?

    result = import_programme([ activity("1", "Alpha", Date.new(2027, 3, 1), Date.new(2027, 3, 31), position: 0) ])

    assert_equal 0, result.dated_trades
    assert_equal [ Date.new(2027, 1, 5), Date.new(2027, 1, 20) ], [ alpha.reload.starts_on, alpha.finishes_on ]
    assert_equal 1, alpha.activities.count
    assert_equal 0, ProgrammeImport.rematch_trade(alpha.reload)
  end

  test "link_existing dates trades against a programme that is already stored" do
    alpha = @structure.trades.create!(name: "Alpha")
    @project.activities.create!(source_uid: "1", name: "Alpha", starts_on: Date.new(2027, 1, 5),
                                finishes_on: Date.new(2027, 1, 20), position: 0)

    result = ProgrammeImport.link_existing(@project)

    assert_equal 1, result.dated_trades
    assert_equal [ Date.new(2027, 1, 5), Date.new(2027, 1, 20) ], [ alpha.reload.starts_on, alpha.finishes_on ]
  end

  test "activity normalisation folds accents and punctuation for matching" do
    trade = @structure.trades.create!(name: "Facade Cladding")
    import_programme([ activity("1", "Façade-Cladding, Level 2", Date.new(2027, 4, 1), Date.new(2027, 4, 30), position: 0) ])

    assert_equal [ Date.new(2027, 4, 1), Date.new(2027, 4, 30) ], [ trade.reload.starts_on, trade.finishes_on ]
    assert trade.programme_dated?
  end
end
