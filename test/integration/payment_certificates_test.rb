# frozen_string_literal: true

require "test_helper"

# Payment schedules imported on a project: the certificate and its Schedule of Values
# stored, the forecast adjusted to certified actuals plus the remaining contract value,
# every certificate visible, and every import/removal on the audit trail.
class AdminPaymentCertificatesTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Cert project #{SecureRandom.hex(3)}", client_name: "Sample Client", currency: "AUD")
    structure = @project.trade_disciplines.find_by!(code: "structure")
    @concrete = structure.trades.create!(name: "Concrete Works", starts_on: Date.new(2026, 9, 1),
                                         finishes_on: Date.new(2028, 6, 30))
    @concrete.set_cost!(amount_cents: 371_104_691)
    @precast = structure.trades.create!(name: "Precast", starts_on: Date.new(2026, 11, 1),
                                        finishes_on: Date.new(2027, 7, 31))
    @precast.set_cost!(amount_cents: 34_514_071)
  end

  def fixture_text
    File.read(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"))
  end

  def upload_certificate(text: fixture_text, filename: "Kyabra St - Payment Schedule November 26.pdf")
    PaymentCertificateImporter.stub(:pdf_text, text) do
      post project_payment_certificates_path(@project), params: {
        document: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"),
                                               "application/pdf", original_filename: filename)
      }
    end
  end

  def confirm(certificate)
    post confirm_project_payment_certificate_path(@project, certificate)
  end

  test "the payment schedule import form shows a working bar while the PDF is processed" do
    sign_in_as @admin

    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "form[data-controller~='import-progress'][data-action*='submit->import-progress#submit']", minimum: 2
    assert_select "[data-import-progress-target='panel'][role='status']", count: 2
    assert_select "[data-import-progress-target='panel'] [role='progressbar']", count: 2
    assert_select "input[type=submit][value='Import payment certificate'][data-import-progress-target='submit']"
    assert_match(/Processing the payment certificate/, response.body)
    assert_match(/Processing the progress claim/, response.body)
  end

  test "uploading a payment schedule saves a draft to review, and confirming applies it to the forecast" do
    sign_in_as @admin

    upload_certificate

    certificate = @project.payment_certificates.sole
    assert_redirected_to project_payment_certificate_path(@project, certificate)
    assert_match(/saved as a draft — review the report/, flash[:notice])
    assert certificate.draft?
    assert_equal 11, certificate.number
    assert_equal 95_716_046, certificate.assessed_cents
    assert_equal 1_112_299_825, certificate.assessed_to_date_cents
    assert_equal 7_293_516_539, certificate.contract_total_cents
    assert_equal @admin, certificate.imported_by
    assert_equal 51, certificate.lines.count
    assert_equal @concrete.id, certificate.lines.find_by!(code: "3.1").trade_id
    assert_nil certificate.lines.find_by!(code: "C").trade_id
    assert_equal 2, certificate.reasons.size
    assert certificate.report["trades"].any?, "the report is built with the draft"
    assert AuditEvent.exists?(auditable_type: "PaymentCertificate", auditable_id: certificate.id,
                              kind: "created", user_id: @admin.id)

    # Nothing is applied until the import is confirmed.
    result = CashFlowForecast.new(@project.reload).call
    assert_not result.certificates?
    assert_equal result.baseline_total_cents, result.forecast_total_cents

    follow_redirect!
    assert_select "h2", text: /Draft — review before importing/
    assert_select "form[action=?] button", confirm_project_payment_certificate_path(@project, certificate), text: "Confirm import"
    assert_select "h2", text: /Certificate report — trades touched/

    confirm(certificate)

    assert_redirected_to project_payment_certificate_path(@project, certificate)
    assert_match(/Payment Schedule No\. 11 imported/, flash[:notice])
    assert certificate.reload.confirmed?
    assert AuditEvent.exists?(auditable_type: "PaymentCertificate", auditable_id: certificate.id,
                              kind: "confirmed", user_id: @admin.id)

    result = CashFlowForecast.new(@project.reload).call
    assert_equal certificate.contract_total_cents, result.forecast_total_cents
    assert_equal 95_716_046, result.certified_actual_by_month[Date.new(2026, 12, 1)]
    assert_equal 1_016_583_779, result.certified_actual_by_month[Date.new(2026, 10, 1)]
  end

  test "confirming twice is harmless and recorded once" do
    sign_in_as @admin
    upload_certificate
    certificate = @project.payment_certificates.sole
    confirm(certificate)
    confirmed_at = certificate.reload.confirmed_at

    confirm(certificate)

    assert_redirected_to project_payment_certificate_path(@project, certificate)
    assert_match(/already imported/, flash[:notice])
    assert_equal confirmed_at, certificate.reload.confirmed_at
    assert_equal 1, AuditEvent.where(auditable_type: "PaymentCertificate", auditable_id: certificate.id,
                                     kind: "confirmed").count
  end

  test "discarding a draft removes it and leaves the forecast alone" do
    sign_in_as @admin
    upload_certificate
    certificate = @project.payment_certificates.sole

    assert_difference -> { PaymentCertificateLine.count }, -51 do
      delete project_payment_certificate_path(@project, certificate)
    end

    assert_redirected_to project_payment_certificates_path(@project)
    assert_match(/draft discarded — nothing was applied to the forecast/, flash[:notice])
    assert_equal 0, @project.payment_certificates.count
    assert AuditEvent.exists?(auditable_type: "PaymentCertificate", auditable_id: certificate.id,
                              kind: "deleted", user_id: @admin.id)
    result = CashFlowForecast.new(@project.reload).call
    assert_not result.certificates?
    assert_equal result.baseline_total_cents, result.forecast_total_cents
  end

  test "the certificates page lists the certificate, the forecast it drives and the import form" do
    sign_in_as @admin
    upload_certificate

    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "h1", text: "Claims"
    assert_select "a", text: /No\. 11/
    assert_select "td", text: /draft — awaiting review/
    assert_select "a", text: /Review →/
    assert_select "input[type=file][name='document']"

    confirm(@project.payment_certificates.sole)
    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "td", text: /in the forecast/
    assert_select "a", text: /View →/
    assert_match /\$72,935,165\.39/, response.body
    assert_match /\$11,122,998\.25/, response.body
  end

  test "the certificate page shows the summary, the mapped lines, the reasons and the forecast effect" do
    sign_in_as @admin
    upload_certificate
    certificate = @project.payment_certificates.sole
    confirm(certificate)

    get project_payment_certificate_path(@project, certificate)

    assert_response :success
    assert_select "h1", text: "Payment Schedule No. 11"
    assert_match /\$957,160\.46/, response.body
    assert_match /\$11,122,998\.25/, response.body
    assert_match /\$72,935,165\.39/, response.body
    assert_select "a[href=?]", project_trade_path(@project, @concrete), text: "Concrete Works"
    assert_select "td", text: /not matched/
    assert_select "h2", text: /Reasons for the assessed difference/
    assert_select "p", text: /Pre-cast/
    assert_match /\$34,627\.50/, response.body
    assert_select "form[action=?] button", project_payment_certificate_path(@project, certificate), text: /Remove certificate/
    # The report attached at import names the trades the certificate moved.
    assert_select "h2", text: /Certificate report — trades touched/
    assert_select "td a[href=?]", project_trade_path(@project, @precast), text: "Precast"
    assert_select "td", text: /VARIATIONS/
    assert_match /\$34,627\.50/, response.body
  end

  test "the project page links to payment certificates and shows the certified actual column" do
    sign_in_as @admin
    upload_certificate
    confirm(@project.payment_certificates.sole)

    get cash_flow_view_path(@project)

    assert_response :success
    assert_select "a[href=?]", project_payment_certificates_path(@project), text: /Claims/
    assert_select "a[href=?]", project_imports_path(@project), text: "Imports"
    refute_match(/Payment certificate · No\. 11/, response.body)
    assert_select "th", text: "Certified (actual)"
    assert_match /\$72,935,165\.39/, response.body
  end

  test "a confirmed certificate with an assessed difference is flagged on the Forecast Summary" do
    sign_in_as @admin
    upload_certificate
    certificate = @project.payment_certificates.sole

    # Draft certificates do not affect the forecast or flag the grid.
    get summary_project_path(@project)
    assert_response :success
    assert_select "td.summary-certificate-diff", count: 0
    assert_no_match(/Flagged payment certificate difference/, response.body)

    confirm(certificate)
    get summary_project_path(@project)
    assert_response :success
    assert_select "td.summary-certificate-diff[title*='Payment Schedule No. 11']"
    assert_select "td.summary-certificate-diff[title*='56,191.12']"
    assert_select "td.summary-certificate-diff svg"
    assert_select "thead .summary-certificate-diff-icon"
    assert_match(/assessment difference flagged/, response.body)
    assert_match(/Flagged payment certificate difference/, response.body)
    assert_match(/Payment Schedule No\. 11/, response.body)
    assert_select "a[href=?]", project_payment_certificate_path(@project, certificate), minimum: 1
    # The Baseline side keeps the same layout: the adjustment row shows dashes, the
    # certificate difference is still flagged there, but no certificate money is added.
    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_select "td.summary-certificate-diff[title*='Payment Schedule No. 11']", text: /—/
    assert_select "thead .summary-certificate-diff-icon"
    assert_match(/Flagged payment certificate difference/, response.body)

    get project_payment_certificate_path(@project, certificate)
    assert_response :success
    assert_select "div", text: /Assessment difference:/
    assert_match(/flagged in the cashflow\s+Summary for/, response.body)
  end

  test "a confirmed certificate's payment summary is shown above the Summary grid" do
    sign_in_as @admin
    upload_certificate
    certificate = @project.payment_certificates.sole

    get summary_project_path(@project)
    assert_select "section#payment-certificate-summary", count: 0, message: "drafts are not in the forecast summary"

    confirm(certificate)
    get summary_project_path(@project)
    assert_response :success
    assert_select "section#payment-certificate-summary" do
      assert_select "h2", text: "Payment certificate summary"
      assert_select "a[href=?]", project_payment_certificate_path(@project, certificate),
                    text: "Payment Schedule No. 11"
      assert_select "td", text: /Dec 2026/
      assert_select "td", text: "$1,013,351.58"
      assert_select "td", text: "$957,160.46"
      assert_select "td", text: /56,191\.12/
      assert_select "td", text: "$11,122,998.25"
      assert_select "td", text: "$72,935,165.39"
    end

    # Same panel on both sides so the layout doesn't change when switching.
    get summary_project_path(@project, side: "baseline")
    assert_response :success
    assert_select "section#payment-certificate-summary" do
      assert_select "h2", text: "Payment certificate summary"
      assert_select "a[href=?]", project_payment_certificate_path(@project, certificate),
                    text: "Payment Schedule No. 11"
    end
  end

  test "a certificate with no assessed difference is not flagged" do
    certificate = @project.payment_certificates.create!(
      number: 12, date_issued: Date.new(2027, 3, 10), reference_date: Date.new(2027, 2, 28),
      payment_due_on: Date.new(2027, 3, 21), claimed_cents: 100_000_00, assessed_cents: 100_000_00,
      previously_certified_cents: 0, assessed_to_date_cents: 100_000_00,
      contract_total_cents: @project.total_cents, confirmed_at: Time.current
    )
    sign_in_as @admin

    get summary_project_path(@project)
    assert_response :success
    assert_select "td.summary-certificate-diff", count: 0
    assert_no_match(/Flagged payment certificate difference/, response.body)
    assert_equal 0, certificate.difference_cents
  end

  test "a file that is not a PDF is refused" do
    sign_in_as @admin

    post project_payment_certificates_path(@project), params: {
      document: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "text/plain",
                                             original_filename: "schedule.txt")
    }

    assert_redirected_to project_payment_certificates_path(@project)
    assert_match(/as a PDF/, flash[:alert])
    assert_equal 0, @project.payment_certificates.count
  end

  test "a PDF that is not a payment schedule is refused" do
    sign_in_as @admin

    upload_certificate(text: "Nothing like a payment schedule at all.")

    assert_redirected_to project_payment_certificates_path(@project)
    assert_match(/does not look like a payment schedule/, flash[:alert])
    assert_equal 0, @project.payment_certificates.count
  end

  test "the same payment schedule cannot be imported twice" do
    sign_in_as @admin
    upload_certificate

    upload_certificate

    assert_redirected_to project_payment_certificates_path(@project)
    assert_match(/already on this project/, flash[:alert])
    assert_equal 1, @project.payment_certificates.count
  end

  test "removing a certificate reverts the forecast and is audited" do
    sign_in_as @admin
    upload_certificate
    certificate = @project.payment_certificates.sole
    confirm(certificate)

    assert_difference -> { PaymentCertificateLine.count }, -51 do
      delete project_payment_certificate_path(@project, certificate)
    end

    assert_redirected_to project_payment_certificates_path(@project)
    assert_match(/Payment Schedule No\. 11 removed/, flash[:notice])
    assert AuditEvent.exists?(auditable_type: "PaymentCertificate", auditable_id: certificate.id,
                              kind: "deleted", user_id: @admin.id)
    result = CashFlowForecast.new(@project.reload).call
    assert_not result.certificates?
    assert_equal result.baseline_total_cents, result.forecast_total_cents
  end

  test "earlier certificates are kept and an earlier one says the latest drives the forecast" do
    older = @project.payment_certificates.create!(
      number: 10, date_issued: Date.new(2026, 11, 10), reference_date: Date.new(2026, 10, 31),
      payment_due_on: Date.new(2026, 11, 21), claimed_cents: 500_000_00, assessed_cents: 480_000_00,
      previously_certified_cents: 9_000_000_00, assessed_to_date_cents: 9_480_000_00,
      contract_works_cents: 71_284_602_79, variations_cents: 1_650_562_60, contract_total_cents: 72_935_165_39,
      confirmed_at: 1.day.ago
    )
    sign_in_as @admin
    upload_certificate
    latest = @project.payment_certificates.find_by!(number: 11)
    confirm(latest)
    latest.reload

    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "a", text: /No\. 10/
    assert_select "a", text: /No\. 11/

    get project_payment_certificate_path(@project, older)
    assert_response :success
    assert_match(/earlier certificate/, response.body)
    assert_select "a[href=?]", project_payment_certificate_path(@project, latest), text: /Latest certificate/

    result = CashFlowForecast.new(@project.reload).call
    assert_equal 7_293_516_539, result.forecast_total_cents, "the latest certificate sets the total"
    assert_equal 48_000_000, result.certified_actual_by_month[Date.new(2026, 11, 1)]
    assert_equal 95_716_046, result.certified_actual_by_month[Date.new(2026, 12, 1)]
  end

  test "a member with project access can open the certificates pages; another project's is not found" do
    sign_in_as @admin
    upload_certificate
    certificate = @project.payment_certificates.sole
    confirm(certificate)
    member = users(:verified_user)
    @project.project_memberships.create!(user: member)
    other = @org.projects.create!(name: "Not shared #{SecureRandom.hex(3)}", currency: "AUD")
    sign_in_as member

    get project_payment_certificates_path(@project)
    assert_response :success

    get project_payment_certificate_path(@project, certificate)
    assert_response :success

    get project_payment_certificates_path(other)
    assert_response :not_found
  end
end
