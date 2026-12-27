# frozen_string_literal: true

require "test_helper"

# Reading the contractor's progress claim XLSX into a draft claim with mapped lines.
class ProgressClaimImporterTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Claim import #{SecureRandom.hex(3)}")
    structure = @project.trade_disciplines.find_by!(code: "structure")
    prelim = @project.trade_disciplines.find_by!(code: "preliminaries")
    variations = @project.trade_disciplines.create!(section: "variations", name: "Variations", code: "variations")
    structure.trades.create!(name: "Concrete Works")
    structure.trades.create!(name: "Formwork / Jump form")
    prelim.trades.create!(name: "Preliminaries")
    prelim.trades.create!(name: "SP1 FEES")
    variations.trades.create!(name: "Additional Acoustic Testing")
  end

  def fixture_path
    Rails.root.join("test/fixtures/files/progress-claim-12.xlsx")
  end

  test "reads the cover metadata, totals and Main Summary lines" do
    claim = ProgressClaimImporter.from_xlsx(fixture_path, project: @project, imported_by: users(:admin_user),
                                                         source_filename: "12. Progress Claim No. 12.xlsx")

    assert_equal 12, claim.number
    assert_equal Date.new(2026, 12, 31), claim.reference_date
    assert_equal Date.new(2027, 1, 21), claim.payment_due_on
    assert_equal 195_000_000, claim.contract_works_cents
    assert_equal 20_000_000, claim.variations_cents
    assert_equal 215_000_000, claim.contract_total_cents
    assert_equal 90_000_000, claim.claimed_to_date_cents
    assert_equal 65_000_000, claim.previously_approved_cents
    assert_equal 25_000_000, claim.this_month_claim_cents
    assert_equal users(:admin_user), claim.imported_by
    assert_equal "12. Progress Claim No. 12.xlsx", claim.source_filename
    assert_nil claim.confirmed_at

    lines = claim.lines.ordered.to_a
    assert_equal 5, lines.size
    assert_equal [ "SP1 FEES", "Preliminaries", "Concrete Works (Incl Pumping)", "Formwork / Jump form", "Additional Acoustic Testing" ],
                 lines.map(&:description)
    assert_equal "variation", lines.last.section
    assert lines.all?(&:trade_id), "all leaf trade and variation rows should map to project trades"
    assert_equal 0, lines.first.this_month_claim_cents
    assert_equal 10_000_000, lines.second.this_month_claim_cents
    assert_equal @project.trades.find_by!(name: "Preliminaries").id, lines.second.trade_id
  end

  test "skips the group row and keeps the variation line" do
    claim = ProgressClaimImporter.from_xlsx(fixture_path, project: @project)

    descriptions = claim.lines.pluck(:description)
    assert_not_includes descriptions, "Structure"
    assert_includes descriptions, "Additional Acoustic Testing"
    assert_equal 25_000_000, claim.matched_this_month_cents
    assert_equal 0, claim.unmatched_this_month_cents
  end

  test "importing the same claim twice is refused" do
    ProgressClaimImporter.from_xlsx(fixture_path, project: @project)

    error = assert_raises(ProgressClaimImporter::Error) do
      ProgressClaimImporter.from_xlsx(fixture_path, project: @project)
    end
    assert_match(/Progress Claim No\. 12 is already on this project/, error.message)
    assert_equal 1, @project.progress_claims.count
  end

  test "a file that is not a progress claim workbook is refused clearly" do
    Tempfile.create([ "bad-progress-claim", ".xlsx" ]) do |file|
      file.write("not a workbook")
      file.flush
      error = assert_raises(ProgressClaimImporter::Error) do
        ProgressClaimImporter.from_xlsx(file.path, project: @project)
      end
      assert_match(/could not be read/i, error.message)
    end
  end
end
