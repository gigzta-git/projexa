# frozen_string_literal: true

require "test_helper"

# Progress claims live in the project's Claims section (payment certificates page):
# upload a contractor's XLSX claim, confirm it to reduce the forecast, then upload
# and confirm the matching payment schedule to certify it.
class ProgressClaimsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Claims project #{SecureRandom.hex(3)}", client_name: "Sample Client", currency: "AUD")
    structure = @project.trade_disciplines.find_by!(code: "structure")
    prelim = @project.trade_disciplines.find_by!(code: "preliminaries")
    variations = @project.trade_disciplines.create!(section: "variations", name: "Variations", code: "variations")
    @months = (Date.new(2026, 12, 1)..Date.new(2027, 4, 1)).step(1.month).to_a
    @periods = @months.to_h { |month| [ month, @project.project_periods.create!(starts_on: month) ] }

    @prelim = monthly_trade(prelim, "Preliminaries", 200_000_00)
    prelim.trades.create!(name: "SP1 FEES")
    @concrete = monthly_trade(structure, "Concrete Works", 100_000_00)
    @formwork = monthly_trade(structure, "Formwork / Jump form", 100_000_00)
    @variation = monthly_trade(variations, "Additional Acoustic Testing", 100_000_00)
  end

  def monthly_trade(discipline, name, cents)
    trade = discipline.trades.create!(name: name, starts_on: @months.first, finishes_on: @months.last.end_of_month)
    @months.each { |month| trade.trade_costs.create!(basis: "monthly", project_period: @periods[month], amount_cents: cents) }
    trade
  end

  def upload_progress_claim(filename: "12. Progress Claim No. 12 (DEC26).xlsx")
    post project_progress_claims_path(@project), params: {
      document: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/progress-claim-12.xlsx"),
                                             "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                                             original_filename: filename)
    }
  end

  def payment_certificate_text
    File.read(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"))
        .sub("Payment Schedule No.:                                11",
             "Payment Schedule No.:                                12")
        .sub("Claim / Reference Date:                              30/11/2026",
             "Claim / Reference Date:                              31/12/2026")
  end

  def upload_payment_certificate
    file = Rails.root.join("test/fixtures/files/payment-schedule-11.txt")
    PaymentCertificateImporter.stub(:pdf_text, payment_certificate_text) do
      post project_payment_certificates_path(@project), params: {
        document: Rack::Test::UploadedFile.new(file, "application/pdf",
                                               original_filename: "Kyabra St - Payment Schedule December 26.pdf")
      }
    end
  end

  def forecast
    CashFlowForecast.new(@project.reload).call
  end

  test "the claims page records progress claims and lists payment certificates together" do
    sign_in_as @admin

    get project_payment_certificates_path(@project)

    assert_response :success
    assert_select "h1", text: "Claims"
    assert_select "section#progress-claims form[action=?]", project_progress_claims_path(@project)
    assert_select "input[type=file][name='document'][accept='.xlsx']"
    assert_select "input[type=submit][value='Import progress claim']"
    assert_match(/No progress claims recorded yet/, response.body)
  end

  test "uploading a progress claim is a draft until confirmed, then reduces the forecast" do
    sign_in_as @admin
    before = forecast.forecast_total_cents

    upload_progress_claim

    claim = @project.progress_claims.sole
    assert_redirected_to project_progress_claim_path(@project, claim)
    assert_match(/saved as a draft/, flash[:notice])
    assert claim.draft?
    assert_equal 12, claim.number
    assert_equal 25_000_000, claim.this_month_claim_cents
    assert_equal 5, claim.lines.count
    assert_equal 25_000_000, claim.matched_this_month_cents
    assert_equal before, forecast.forecast_total_cents, "a draft does not change the forecast"
    assert AuditEvent.exists?(auditable_type: "ProgressClaim", auditable_id: claim.id, kind: "created")

    follow_redirect!
    assert_select "h1", text: "Progress Claim No. 12"
    assert_select "h2", text: /Draft — review before applying/
    assert_select "form[action=?] button", confirm_project_progress_claim_path(@project, claim),
                  text: "Confirm progress claim"
    assert_match(/\$250,000\.00 matched/, response.body)

    post confirm_project_progress_claim_path(@project, claim)

    assert_redirected_to project_progress_claim_path(@project, claim)
    assert claim.reload.confirmed?
    assert_not claim.certified?
    assert_match(/Progress Claim No\. 12 applied/, flash[:notice])
    assert AuditEvent.exists?(auditable_type: "ProgressClaim", auditable_id: claim.id, kind: "confirmed")

    result = forecast
    assert result.progress_claims?
    assert_equal 25_000_000, result.uncertified_progress_claim_total_cents
    assert_equal before, result.forecast_total_cents, "the trade totals are preserved"
    assert_equal 25_000_000, result.forecast_by_month[Date.new(2026, 12, 1)]
    assert_operator result.forecast_by_month[Date.new(2027, 1, 1)], :>, 50_000_000,
                    "the balance is spread into following months with values"

    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "th", text: "Progress claim"
    assert_select "th", text: "Payment certificate"
    assert_select "th", text: "Certified"
    assert_select "th", text: "Non-certified"
    assert_select "td", text: "$250,000.00", minimum: 2
    assert_select "td", text: "Not certified yet"

    get summary_project_path(@project)
    assert_response :success
    assert_select "#progress-claim-summary" do
      assert_select "a[href=?]", project_progress_claim_path(@project, claim), text: "Progress Claim No. 12"
      assert_select "td", text: "Uncertified — reducing forecast"
    end
    assert_select "#summary-tiles", text: /\$2,500,000\.00/
    assert_select "[data-progress-claim-memo='#{claim.id}']" do
      assert_select "a[href=?]", project_progress_claim_path(@project, claim), text: "Progress Claim No. 12"
      assert_select "td", text: /\$250,000\.00/
    end
  end

  test "confirming the payment certificate for a claim certifies it, and removing the certificate returns it to uncertified" do
    sign_in_as @admin
    upload_progress_claim
    claim = @project.progress_claims.sole
    post confirm_project_progress_claim_path(@project, claim)
    reduced_total = forecast.forecast_total_cents

    upload_payment_certificate
    certificate = @project.payment_certificates.sole
    assert_redirected_to project_payment_certificate_path(@project, certificate)
    assert certificate.draft?
    assert_not claim.reload.certified?, "a draft certificate does not certify the claim"

    post confirm_project_payment_certificate_path(@project, certificate)

    assert_redirected_to project_payment_certificate_path(@project, certificate)
    assert_match(/Progress claim No\. 12 now certified/, flash[:notice])
    assert claim.reload.certified?
    assert_equal certificate, claim.certified_by_certificate
    assert AuditEvent.exists?(auditable_type: "ProgressClaim", auditable_id: claim.id, kind: "certified")
    result = forecast
    assert result.certificates?
    assert_empty result.uncertified_progress_claim_by_month
    assert_equal certificate.contract_total_cents, result.forecast_total_cents

    # Both sides show the correspondence: the claim shows its certificate and the
    # certificate lists the claim it certifies.
    get project_payment_certificate_path(@project, certificate)
    assert_select "div", text: /Certifies/
    assert_select "a[href=?]", project_progress_claim_path(@project, claim), text: "Progress Claim No. 12"
    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "h1", text: "Claims"
    assert_select "td", text: /certified by/
    assert_select "a[href=?]", project_progress_claim_path(@project, claim), text: "Progress Claim No. 12"
    assert_select "td", text: /Schedule No\. 12/

    get summary_project_path(@project)
    assert_select "[data-progress-claim-memo]", count: 0
    assert_select "#progress-claim-summary td", text: /Certified by/
    assert_select "#progress-claim-summary a[href=?]", project_payment_certificate_path(@project, certificate),
                  text: "Schedule No. 12"

    delete project_payment_certificate_path(@project, certificate)
    assert_redirected_to project_payment_certificates_path(@project)
    assert_match(/Progress claim No\. 12 returned to uncertified/, flash[:notice])
    assert_not claim.reload.certified?
    assert_nil claim.certified_by_certificate_id
    result = forecast
    assert_not result.certificates?
    assert_equal reduced_total, result.forecast_total_cents, "the uncertified reduction returns"
  end

  test "discarding a draft progress claim leaves the forecast alone" do
    sign_in_as @admin
    before = forecast.forecast_total_cents
    upload_progress_claim
    claim = @project.progress_claims.sole

    delete project_progress_claim_path(@project, claim)

    assert_redirected_to project_payment_certificates_path(@project, anchor: "progress-claims")
    assert_match(/draft discarded — nothing was applied to the forecast/, flash[:notice])
    assert_equal 0, @project.progress_claims.count
    assert_equal before, forecast.forecast_total_cents
    assert AuditEvent.exists?(auditable_type: "ProgressClaim", auditable_id: claim.id, kind: "deleted")
  end

  test "non-XLSX uploads are refused" do
    sign_in_as @admin

    post project_progress_claims_path(@project), params: {
      document: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"),
                                             "application/pdf", original_filename: "claim.pdf")
    }

    assert_redirected_to project_payment_certificates_path(@project, anchor: "progress-claims")
    assert_match(/Upload the progress claim as an XLSX workbook/, flash[:alert])
    assert_equal 0, @project.progress_claims.count
  end
  test "the claims page matches a progress claim to a draft payment certificate before confirmation" do
    sign_in_as @admin
    claim = @project.progress_claims.create!(
      number: 12, reference_date: Date.new(2026, 12, 31), payment_due_on: Date.new(2027, 1, 21),
      confirmed_at: Time.current, this_month_claim_cents: 1_000_000_00
    )
    certificate = @project.payment_certificates.create!(
      number: 11, date_issued: Date.new(2027, 1, 10), reference_date: Date.new(2026, 12, 31),
      payment_due_on: Date.new(2027, 1, 21), claimed_cents: 1_000_000_00, assessed_cents: 900_000_00,
      previously_certified_cents: 0, assessed_to_date_cents: 900_000_00,
      contract_works_cents: 5_000_000_00, variations_cents: 0, contract_total_cents: 5_000_000_00
    )

    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "section#progress-claims td", text: /Schedule No\. 11/
    assert_select "section#progress-claims td", text: /draft/
    assert_select "section#progress-claims td", text: /\$900,000\.00/
    assert_select "section#progress-claims td", text: /matched to draft Schedule No\. 11/
    assert_select "td", text: /Progress Claim No\. #{claim.number}/
    assert_equal claim, @project.progress_claims.sole
    assert_not certificate.confirmed?
  end
end
