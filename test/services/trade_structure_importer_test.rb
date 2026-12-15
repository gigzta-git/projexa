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
