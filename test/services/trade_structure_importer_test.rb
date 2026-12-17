# frozen_string_literal: true

require "test_helper"

# The importer works by column position, because the client workbook has duplicate
# IDs, leading spaces, subtotal rows and a second reporting block underneath.
class TradeStructureImporterTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Import test")
  end

  def rows
    jan = Date.new(2027, 1, 1)
    feb = Date.new(2027, 2, 1)
    [
      [ "", "", "", "", nil, nil ],
      [ "", "ID", "ITEM", "AMOUNT", jan, feb ],
      [ "", "1", "Preliminaries", 20_000.0, 15_000.0, 5_000.0 ],
      [ "", "", "Excavation and Shoring", nil, nil, nil ],
      [ "", "2", " Excavation", 30_000.0, 20_000.0, 10_000.0 ],
      [ "", "3", "Piling and Shotcrete", 12_000.0, 6_000.0, 6_000.0 ],
      [ "", "", "Fit Out", nil, nil, nil ],
      [ "", "19", "Joinery Subcontractor", 8_000.0, 8_000.0, nil ],
      [ "", "64", "Variations", 9_000.0, nil, nil ],
      [ "", "", "CONSTRUCTION COSTS", 70_000.0, nil, nil ],
      [ "", "65", "Margin", 5_000.0, 2_500.0, 2_500.0 ],
      [ "", "66", "Agreed Value Management Items", -1_000.0, -1_000.0, nil ],
      [ "", "", "Total Contract Works", 74_000.0, nil, nil ],
      [ "", "", "PCG Reporting Version", nil, nil, nil ],
      [ "", "1", "WUC", nil, Date.new(2027, 1, 1), 46_023.0 ]
    ]
  end

  test "the structure and its money import by the sheet's own grouping" do
    importer = TradeStructureImporter.new(project: @project)
    importer.import(rows)

    # The sheet's discipline names match the standard set, so none are duplicated.
    assert_equal Project::STANDARD_DISCIPLINES.size, @project.trade_disciplines.count
    excavation = @project.trade_disciplines.find_by(name: "Excavation and Shoring")
    assert_equal %w[Excavation Piling\ and\ Shotcrete], excavation.trades.ordered.map(&:name)
    assert_equal 42_000_00, excavation.total_cents
    assert_equal 30_000_00, excavation.trades.find_by!(name: "Excavation").budget_cents,
                 "the imported total becomes the trade's budget"

    fit_out = @project.trade_disciplines.find_by(name: "Fit Out")
    assert_equal 8_000_00, fit_out.total_cents
    assert_equal 1, fit_out.trades.count
  end

  test "preliminaries and the commercial block get their own sections" do
    TradeStructureImporter.new(project: @project).import(rows)

    prelims = @project.trade_disciplines.find_by(name: "Preliminaries")
    assert_equal "preliminaries", prelims.section
    assert_equal 20_000_00, prelims.total_cents

    commercial = @project.trade_disciplines.find_by(name: "Commercial")
    assert_equal "commercial", commercial.section
    assert_equal 4_000_00, commercial.total_cents, "margin less the agreed value-management credit"
  end

  test "subtotal and reporting rows are never imported as trades" do
    TradeStructureImporter.new(project: @project).import(rows)

    names = @project.trades.pluck(:name)
    assert_not_includes names, "CONSTRUCTION COSTS"
    assert_not_includes names, "Total Contract Works"
    assert_not_includes names, "WUC"
    assert_not_includes names, "PCG Reporting Version"
  end

  test "a row with a total but no monthly spread is not imported" do
    TradeStructureImporter.new(project: @project).import(rows)

    assert_not_includes @project.trades.pluck(:name), "Variations",
                        "its itemised lines are imported, so the parent row carries no money"
  end

  def rows_with_variations
    jan = Date.new(2027, 1, 1)
    feb = Date.new(2027, 2, 1)
    [
      [ "", "ID", "ITEM", "AMOUNT", jan, feb ],
      [ "", "", "Structure", nil, nil, nil ],
      [ "", "1", "Formwork", 100_000.0, 60_000.0, 40_000.0 ],
      [ "", "64", "CONSTRUCTION COSTS", 100_000.0, nil, nil ],
      [ "", "65", "Margin", 10_000.0, 5_000.0, 5_000.0 ],
      [ "", "", "Total Contract Works", 110_000.0, nil, nil ],
      [ "", "", "Variations", 30_000.0, nil, nil ],
      [ "", "1", "Extra glazing", 20_000.0, 20_000.0, nil ],
      [ "", "2", "Omitted joinery", 10_000.0, nil, 10_000.0 ],
      [ "", "", "Total Contract Works", 140_000.0, nil, nil ]
    ]
  end

  test "a variations block becomes its own discipline apart from Commercial" do
    importer = TradeStructureImporter.new(project: @project)
    importer.import(rows_with_variations)

    names = @project.trade_disciplines.ordered.map(&:name)
    assert_includes names, "Variations"
    assert_operator names.index("Variations"), :>, names.index("Commercial"),
                    "the Variations group sits after Commercial"

    variations = @project.trade_disciplines.find_by!(name: "Variations")
    assert_equal "variations", variations.section
    assert_equal [ "Extra glazing", "Omitted joinery" ], variations.trades.ordered.map(&:name)
    assert_equal 30_000_00, variations.total_cents, "the itemised lines carry the block's money"

    commercial = @project.trade_disciplines.find_by!(name: "Commercial")
    assert_equal [ "Margin" ], commercial.trades.pluck(:name), "Margin stays Commercial, not variations"
    assert_equal 140_000_00, @project.reload.total_cents
  end

  test "a variations heading with monthly money is imported as a trade inside the group" do
    jan = Date.new(2027, 1, 1)
    feb = Date.new(2027, 2, 1)
    rows = [
      [ "", "ID", "ITEM", "AMOUNT", jan, feb ],
      [ "", "", "Structure", nil, nil, nil ],
      [ "", "1", "Formwork", 100_000.0, 60_000.0, 40_000.0 ],
      [ "", "64", "CONSTRUCTION COSTS", 100_000.0, nil, nil ],
      [ "", "", "Total Contract Works", 100_000.0, nil, nil ],
      [ "", "", "Variations", 25_000.0, 15_000.0, 10_000.0 ],
      [ "", "", "Total Contract Works", 125_000.0, nil, nil ]
    ]

    TradeStructureImporter.new(project: @project).import(rows)

    variations = @project.trade_disciplines.find_by!(name: "Variations")
    assert_equal [ "Variations" ], variations.trades.pluck(:name)
    assert_equal 25_000_00, variations.total_cents
  end

  test "a re-import moves variation lines previously imported under Commercial into the group" do
    commercial = @project.trade_disciplines.find_by!(name: "Commercial")
    legacy = commercial.trades.create!(name: "Extra glazing", starts_on: Date.new(2027, 1, 1),
                                       finishes_on: Date.new(2027, 1, 31))
    legacy.set_cost!(amount_cents: 20_000_00)

    TradeStructureImporter.new(project: @project).import(rows_with_variations)

    assert_equal 1, @project.trades.where(name: "Extra glazing").count, "no duplicate is created"
    assert_equal "Variations", legacy.reload.trade_discipline.name
    variations = @project.trade_disciplines.find_by!(name: "Variations")
    assert_equal [ "Extra glazing", "Omitted joinery" ], variations.trades.ordered.map(&:name)
    assert_equal 30_000_00, variations.total_cents
    assert_equal [ "Margin" ], commercial.reload.trades.pluck(:name)
  end

  test "a re-import leaves a trade with its own activities untouched" do
    TradeStructureImporter.new(project: @project).import(rows)
    excavation = @project.trade_disciplines.find_by(name: "Excavation and Shoring")
                        .trades.find_by!(name: "Excavation")
    excavation.trade_activities.create!(name: "Cut", amount_cents: 30_000_00,
                                        starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 2, 28),
                                        spread: "even")

    importer = TradeStructureImporter.new(project: @project)
    importer.import(rows)

    assert_equal({ Date.new(2027, 1, 1) => 15_000_00, Date.new(2027, 2, 1) => 15_000_00 },
                 excavation.trade_costs.monthly.joins(:project_period)
                           .pluck("project_periods.starts_on", :amount_cents).to_h,
                 "the activity breakdown is kept, not replaced by the workbook's months")
    assert_operator importer.result.skipped, :>=, 1, "the curated trade is skipped"
  end

  test "imported trades are marked so a re-import can refresh them" do
    TradeStructureImporter.new(project: @project).import(rows)

    assert_equal [ "imported" ], @project.trades.pluck(:origin).uniq
  end

  test "re-importing replaces the money instead of doubling it" do
    TradeStructureImporter.new(project: @project).import(rows)
    first_total = @project.total_cents

    TradeStructureImporter.new(project: @project).import(rows)

    assert_equal first_total, @project.reload.total_cents
    assert_equal 1, @project.trades.where(name: "Excavation").count
  end

  test "a trade with money and no dates gets the months its money falls in" do
    TradeStructureImporter.new(project: @project).import(rows)

    trade = @project.trades.find_by(name: "Excavation")
    assert_equal Date.new(2027, 1, 1), trade.starts_on
    assert_equal Date.new(2027, 2, 28), trade.finishes_on
  end

  test "supplied dates win over the money months" do
    dates = { "Excavation" => [ Date.new(2027, 3, 1), Date.new(2027, 5, 31) ] }
    TradeStructureImporter.new(project: @project, dates: dates).import(rows)

    trade = @project.trades.find_by(name: "Excavation")
    assert_equal Date.new(2027, 3, 1), trade.starts_on
    assert_equal Date.new(2027, 5, 31), trade.finishes_on
  end
  test "re-importing a workbook resets each trade's budget to its new imported total" do
    importer = TradeStructureImporter.new(project: @project)
    importer.import(rows)
    excavation = @project.trades.find_by!(name: "Excavation")
    assert_equal 30_000_00, excavation.budget_cents

    changed = rows.deep_dup
    changed[4] = [ "", "2", " Excavation", 40_000.0, 25_000.0, 15_000.0 ]
    TradeStructureImporter.new(project: @project).import(changed)

    excavation.reload
    assert_equal 40_000_00, excavation.total_cents
    assert_equal 40_000_00, excavation.budget_cents
    assert_not excavation.over_budget?
  end
end
