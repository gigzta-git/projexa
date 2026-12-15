# frozen_string_literal: true

require "test_helper"

# Imports write inside a transaction with the project row locked: a failure halfway
# leaves nothing half-written, and the money laid down by the trade form is atomic too.
class ImportSafetyTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Safety #{SecureRandom.hex(3)}", currency: "AUD")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
  end

  def workbook_rows
    months = [ Date.new(2027, 1, 1), Date.new(2027, 2, 1) ]
    [
      [ "", "ID", "ITEM", "AMOUNT", *months ],
      [ "", "", "Structure", nil, nil, nil ],
      # Two different names that slugify to the same code: the second trade's insert
      # hits the unique (trade_discipline_id, code) index and must roll the first back.
      [ "", "1", "Formwork A", 100.0, 50.0, 50.0 ],
      [ "", "2", "Formwork-A", 200.0, 100.0, 100.0 ]
    ]
  end

  test "a workbook import that fails halfway is rolled back completely" do
    importer = TradeStructureImporter.new(project: @project)

    assert_raises(ActiveRecord::RecordNotUnique) do
      importer.import(workbook_rows)
    end

    @project.reload
    assert_equal 0, @project.trades.count, "the first trade is rolled back with the failure"
    assert_equal 0, @project.project_periods.count, "the month buckets are rolled back too"
    assert_nil @project.imports.first
  end

  test "a good workbook still imports after the failed attempt rolled back" do
    good_rows = [
      [ "", "ID", "ITEM", "AMOUNT", Date.new(2027, 1, 1), Date.new(2027, 2, 1) ],
      [ "", "", "Structure", nil, nil, nil ],
      [ "", "1", "Formwork", 100.0, 50.0, 50.0 ]
    ]

    TradeStructureImporter.new(project: @project.reload).import(good_rows)

    assert_equal [ "Formwork" ], @project.trades.pluck(:name)
    assert_equal 100_00, @project.total_cents
  end

  test "a programme import that fails after writing activities is rolled back completely" do
    trade = @structure.trades.create!(name: "Excavation", starts_on: Date.new(2027, 1, 4),
                                      finishes_on: Date.new(2027, 4, 30))
    text = File.read(Rails.root.join("test/fixtures/files/programme.xml"))
    project = @project.reload
    # Fail at the very last step (recording the import time), after activities and
    # links have been written inside the lock.
    project.define_singleton_method(:update!) { |*| raise "boom" }

    assert_raises(RuntimeError) do
      ProgrammeImport.new(project: project, format: :xml).import(text)
    end

    assert_equal 0, @project.activities.count, "activities are rolled back"
    assert_equal 0, TradeActivity.count, "links are rolled back"
    assert_equal [ Date.new(2027, 1, 4), Date.new(2027, 4, 30) ],
                 [ trade.reload.starts_on, trade.finishes_on ], "the trade dates are untouched"
  end

  test "a certificate import that fails while building its report is rolled back completely" do
    text = File.read(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"))
    parsed = PaymentCertificateImporter.parse(text)

    PaymentCertificateReport.stub(:build, ->(*) { raise "boom" }) do
      assert_raises(RuntimeError) do
        PaymentCertificateImporter.new(project: @project.reload).import(parsed)
      end
    end

    assert_equal 0, @project.payment_certificates.count, "the certificate is rolled back"
    assert_equal 0, PaymentCertificateLine.count, "its lines are rolled back"

    certificate = PaymentCertificateImporter.new(project: @project.reload).import(parsed)
    assert_equal 51, certificate.lines.count, "a retry works cleanly"
  end
end
