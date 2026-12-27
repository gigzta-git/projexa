# frozen_string_literal: true

require "test_helper"

# One-trade activity spreadsheet import: valid rows replace the trade's activities,
# invalid and over-total rows are reported without blocking the valid ones.
class TradeActivityImporterTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Activity import #{SecureRandom.hex(3)}")
    @discipline = @project.trade_disciplines.find_by(code: "structure")
    @trade = @discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                        finishes_on: Date.new(2027, 3, 31))
    @trade.set_cost!(amount_cents: 600_000_00, spread: "even")
    @trade.trade_activities.create!(name: "Old activity", amount_cents: 100_000_00,
                                    starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 31),
                                    spread: "even")
  end

  test "imports valid rows, replaces existing activities and reports rejected rows" do
    result = TradeActivityImporter.call(path: Rails.root.join("test/fixtures/files/trade-activities.xlsx"), trade: @trade)

    assert_equal 3, result.imported_count
    assert_equal 1, result.replaced_count
    assert_equal [ 4, 5 ], result.rejected.map { |entry| entry[:row] }
    assert_match(/Cost could not be read/, result.rejected.first[:message])
    assert_match(/over its total of \$600,000\.00/, result.rejected.last[:message])

    @trade.reload
    assert_equal [ "Levels 1-2", "No dates yet", "Levels 3" ], @trade.trade_activities.order(:id).pluck(:name)
    undated = @trade.trade_activities.find_by(name: "No dates yet")
    assert_nil undated.starts_on
    assert_nil undated.finishes_on
    assert_equal 600_000_00, @trade.total_cents, "undated activities leave their cost on the trade"
    assert_equal 600_000_00, @trade.budget_cents
  end

  test "keeps locked activities while replacing unlocked ones and counts locked costs toward the total" do
    locked = @trade.trade_activities.create!(name: "Retained", amount_cents: 100_000_00,
                                             starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 3, 31),
                                             spread: "even")

    result = TradeActivityImporter.call(path: Rails.root.join("test/fixtures/files/trade-activities.xlsx"),
                                        trade: @trade, keep_activity_ids: [ locked.id ])

    assert_equal 3, result.imported_count
    assert_equal 1, result.kept_count
    assert_equal 1, result.replaced_count
    assert_equal [ 4, 5 ], result.rejected.map { |entry| entry[:row] }
    names = @trade.reload.trade_activities.order(:id).pluck(:name)
    assert_equal [ "Retained", "Levels 1-2", "No dates yet", "Levels 3" ], names
    assert_equal 600_000_00, @trade.total_cents
  end

  test "rejects a spreadsheet row whose name matches a locked activity" do
    locked = @trade.trade_activities.create!(name: "Levels 1-2", amount_cents: 120_000_00,
                                             starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 28),
                                             spread: "even")

    result = TradeActivityImporter.call(path: Rails.root.join("test/fixtures/files/trade-activities.xlsx"),
                                        trade: @trade, keep_activity_ids: [ locked.id ])

    assert_equal [ 2, 4, 5 ], result.rejected.map { |entry| entry[:row] }
    assert_match(/matches a locked activity/, result.rejected.first[:message])
    assert_equal [ "Levels 1-2", "No dates yet", "Levels 3" ], @trade.reload.trade_activities.order(:id).pluck(:name)
  end

  test "leaves the trade's activities alone when the workbook cannot be read" do
    path = Rails.root.join("test/fixtures/files/test.txt")
    assert_raises(TradeActivityImporter::Error) do
      TradeActivityImporter.call(path: path, trade: @trade)
    end
    assert_equal [ "Old activity" ], @trade.reload.trade_activities.pluck(:name)
  end
end
