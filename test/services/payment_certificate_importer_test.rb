# frozen_string_literal: true

require "test_helper"

# Reading the assessor's payment schedule: the summary block, the Schedule of Values
# and the reasons for the assessed difference, with nothing invented.
class PaymentCertificateImporterTest < ActiveSupport::TestCase
  setup do
    @text = File.read(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"))
    @parsed = PaymentCertificateImporter.parse(@text)
    @summary = @parsed[:summary]
    @project = Project.create!(organization: organizations(:acme), name: "Cert parse #{SecureRandom.hex(3)}")
  end

  test "the summary block gives the certificate's numbers and dates" do
    assert_equal 11, @summary[:number]
    assert_equal Date.new(2026, 12, 10), @summary[:date_issued]
    assert_equal Date.new(2026, 11, 30), @summary[:reference_date]
    assert_equal Date.new(2026, 12, 21), @summary[:payment_due_on]
    assert_equal 101_335_158, @summary[:claimed_cents]
    assert_equal 95_716_046, @summary[:assessed_cents]
    assert_equal 1_016_583_779, @summary[:previously_certified_cents]
    assert_equal 1_112_299_825, @summary[:assessed_to_date_cents]
    assert_equal 9_571_605, @summary[:gst_cents]
    assert_equal 105_287_651, @summary[:total_incl_gst_cents]
    assert_equal 7_128_460_279, @summary[:contract_works_cents]
    assert_equal 165_056_260, @summary[:variations_cents]
    assert_equal 7_293_516_539, @summary[:contract_total_cents]
  end

  test "the Schedule of Values lines add back to the certificate's totals, to the cent" do
    lines = @parsed[:lines]

    assert_equal 51, lines.size
    assert_equal @summary[:contract_total_cents], lines.sum { |line| line[:contract_value_cents] }
    assert_equal @summary[:assessed_to_date_cents], lines.sum { |line| line[:assessed_to_date_cents] }
    assert_equal @summary[:previously_certified_cents], lines.sum { |line| line[:previously_certified_cents] }
    assert_equal @summary[:assessed_cents], lines.sum { |line| line[:this_month_assessed_cents] }
  end

  test "the group rows are left out so nothing is counted twice" do
    descriptions = @parsed[:lines].map { |line| line[:description] }

    assert_includes descriptions, "Excavation"
    assert_includes descriptions, "Piling and Shotcrete"
    assert_not_includes descriptions, "Excavation and Shoring"
    assert_not_includes descriptions, "Structure"
    assert_not_includes descriptions, "TOTAL CONTRACT WORKS"
    assert_not_includes descriptions, "CONSTRUCTION COSTS"
  end

  test "a line carries its value, certified amounts, percentage, difference and comment" do
    precast = @parsed[:lines].find { |line| line[:description] == "Precast" }

    assert_equal "3.5", precast[:code]
    assert_equal 34_514_071, precast[:contract_value_cents]
    assert_equal 3_462_750, precast[:claimed_to_date_cents]
    assert_equal 0, precast[:assessed_to_date_cents]
    assert_equal(-3_462_750, precast[:difference_cents])
    assert_equal "10.03", precast[:percent_claimed]
    assert_equal "See attachment 2", precast[:comment]
  end

  test "a wrapped description still parses as one line" do
    consultants = @parsed[:lines].find { |line| line[:code] == "7.3" }

    assert_equal "Consultants Cost", consultants[:description]
    assert_equal 224_577_500, consultants[:contract_value_cents]
    assert_equal 141_244_388, consultants[:assessed_to_date_cents]
    assert_equal 8_295_860, consultants[:this_month_assessed_cents]
  end

  test "the aggregate variations line is kept and the margin is negative as printed" do
    variations = @parsed[:lines].find { |line| line[:description] == "VARIATIONS" }
    margin = @parsed[:lines].find { |line| line[:description] == "Margin" }
    avmi = @parsed[:lines].find { |line| line[:description] == "Agreed Value Management Items" }

    assert_equal "C", variations[:code]
    assert_equal 165_056_260, variations[:contract_value_cents]
    assert_equal 102_904_529, variations[:assessed_to_date_cents]
    assert_equal 10_263_306, variations[:this_month_assessed_cents]
    assert_equal 505_653_211, margin[:contract_value_cents]
    assert_equal(-80_426_300, avmi[:contract_value_cents])
  end

  test "the reasons for the assessed difference are read with their amounts" do
    reasons = @parsed[:reasons]

    assert_equal 2, reasons.size
    assert_equal "Pre-cast", reasons[0]["description"]
    assert_equal 3_462_750, reasons[0]["amount_cents"]
    assert_match(/not listed in contract Item 34/, reasons[0]["reason"])
    assert_match(/no drawings, submission records/, reasons[0]["reason"])
    assert_equal "Consultant costs", reasons[1]["description"]
    assert_equal 2_156_362, reasons[1]["amount_cents"]
  end

  test "importing maps the lines to the project's trades by name and keeps the rest visible" do
    structure = @project.trade_disciplines.find_by!(code: "structure")
    precast = structure.trades.create!(name: "Precast", starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 3, 31))
    concrete = structure.trades.create!(name: "Concrete Works", starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 3, 31))

    certificate = PaymentCertificateImporter.new(project: @project).import(@parsed)
    lines = certificate.lines.ordered.to_a

    assert_equal 51, lines.size
    assert_equal precast.id, lines.find { |line| line.description == "Precast" }.trade_id
    assert_equal concrete.id, lines.find { |line| line.description == "Concrete Works (incl. Pumping)" }.trade_id
    assert_nil lines.find { |line| line.description == "VARIATIONS" }.trade_id
    assert_equal 2, certificate.reasons.size
  end

  test "importing attaches a report of the trades the certificate moved" do
    structure = @project.trade_disciplines.find_by!(code: "structure")
    precast = structure.trades.create!(name: "Precast", starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 3, 31))
    scaffold = structure.trades.create!(name: "Scaffold", starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 3, 31))
    concrete = structure.trades.create!(name: "Concrete Works", starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 3, 31))

    certificate = PaymentCertificateImporter.new(project: @project).import(@parsed)
    report = certificate.reload.report

    touched = report["trades"].index_by { |row| row["trade_name"] }
    # Precast was claimed but assessed down; Scaffold was assessed money this claim.
    assert_equal [ "Precast", "Scaffold" ], touched.keys.sort
    assert_equal(-3_462_750, touched["Precast"]["difference_cents"])
    assert_equal 2_499_450, touched["Scaffold"]["this_month_assessed_cents"]
    assert_equal precast.id, touched["Precast"]["trade_id"]
    assert_equal scaffold.id, touched["Scaffold"]["trade_id"]
    # Concrete Works had no movement this claim.
    assert_equal 2, report["trades_touched_count"]
    assert_operator report["trades_unchanged_count"], :>=, 1
    assert_nil touched[concrete.name]

    unmapped = report["unmapped_lines"].index_by { |row| row["description"] }
    assert_equal 10_263_306, unmapped["VARIATIONS"]["this_month_assessed_cents"]
    assert_equal 7_293_516_539, report["totals"]["contract_total_cents"]
    assert_equal 6_181_216_714, report["totals"]["remaining_cents"]
    assert_equal Time.zone.parse(report["generated_at"]).to_date, Date.current
  end

  test "importing the same payment schedule twice is refused" do
    PaymentCertificateImporter.new(project: @project).import(@parsed)

    error = assert_raises(PaymentCertificateImporter::Error) do
      PaymentCertificateImporter.new(project: @project).import(@parsed)
    end

    assert_match(/already on this project/, error.message)
    assert_equal 1, @project.payment_certificates.count
  end

  test "a document that is not a payment schedule is refused" do
    error = assert_raises(PaymentCertificateImporter::Error) do
      PaymentCertificateImporter.parse("Just some notes, nothing like a payment schedule.")
    end

    assert_match(/does not look like a payment schedule/, error.message)
  end
  test "pdf_text prefers pdftotext and falls back to pdf-reader when poppler is missing or fails" do
    status = Struct.new(:success?).new(true)
    Open3.stub(:capture2, [ "schedule text", status ]) do
      assert_equal "schedule text", PaymentCertificateImporter.pdf_text("schedule.pdf")
    end

    fake_pdf = Struct.new(:pages).new([ Struct.new(:text).new("fallback text") ])
    Open3.stub(:capture2, ->(*) { raise Errno::ENOENT }) do
      PDF::Reader.stub(:new, fake_pdf) do
        assert_equal "fallback text", PaymentCertificateImporter.pdf_text("schedule.pdf")
      end
    end

    failed = Struct.new(:success?).new(false)
    Open3.stub(:capture2, [ "", failed ]) do
      PDF::Reader.stub(:new, ->(*) { raise PDF::Reader::MalformedPDFError, "broken pdf" }) do
        error = assert_raises(PaymentCertificateImporter::Error) do
          PaymentCertificateImporter.pdf_text("schedule.pdf")
        end
        assert_match(/PDF could not be read/, error.message)
      end
    end
  end

  test "the total including GST parses when PDF::Reader wraps the amount inside the title" do
    wrapped = @text.sub(
      /TOTAL AMOUNT OF THIS PAYMENT\nSCHEDULE \(INCL\. GST\)\n\s*([\d,]+\.\d{2})/,
      "TOTAL AMOUNT OF THIS PAYMENT\n\\1\nSCHEDULE (INCL. GST)"
    )
    assert_not_equal @text, wrapped, "the fixture was rewritten into the wrapped layout"

    parsed = PaymentCertificateImporter.parse(wrapped)
    assert_equal 105_287_651, parsed[:summary][:total_incl_gst_cents]
  end

  test "a document whose Schedule of Values cannot be read is refused" do
    summary_only = @text.lines.take_while { |line| !line.include?("ATTACHMENT 1") }.join
    error = assert_raises(PaymentCertificateImporter::Error) do
      PaymentCertificateImporter.parse(summary_only)
    end
    assert_match(/Schedule of Values could not be read/, error.message)
  end
end
