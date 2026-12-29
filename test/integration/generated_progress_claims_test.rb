# frozen_string_literal: true

require "test_helper"

# Members generate progress claims from a cash flow's trade breakdown, save drafts,
# issue them to the client and download the PDF.
class GeneratedProgressClaimsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Generated claims #{SecureRandom.hex(3)}", currency: "AUD")
    @flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", owner: @admin)
    structure = @flow.trade_disciplines.find_by!(code: "structure")
    @trade = structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 12, 31))
    @trade.set_cost!(amount_cents: 600_000_00)
    @variation = @project.project_variations.create!(description: "Extra glazing", amount_cents: 60_000_00,
                                                     starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 3, 31),
                                                     effect: "hold_pc")
    @member = @org.users.create!(username: "claim_member_#{SecureRandom.hex(3)}",
                                 email: "claim_member_#{SecureRandom.hex(3)}@example.com",
                                 password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :member)
    @flow.cash_flow_shares.create!(user: @member)
  end

  def line_params(trade_amount:, variation_amount: "0")
    { @trade.id.to_s => { this_month_claim: trade_amount },
      "variation-#{@variation.id}" => { this_month_claim: variation_amount } }
  end

  test "a member generates, edits and issues a progress claim and it affects the forecast on issue" do
    sign_in_as @member
    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "a[href=?]", new_project_progress_claim_path(@project), text: "Generate progress claim"

    get new_project_progress_claim_path(@project)
    assert_response :success
    assert_select "input[name='lines[#{@trade.id}][this_month_claim]']"
    assert_select "input[name='lines[variation-#{@variation.id}][this_month_claim]']"

    post generate_project_progress_claims_path(@project), params: {
      progress_claim: { number: "1", reference_date: "2027-03-31", payment_due_on: "2027-04-21" },
      lines: line_params(trade_amount: "300000", variation_amount: "30000")
    }
    claim = @flow.progress_claims.sole
    assert claim.generated?
    assert claim.draft?
    assert_equal 1, claim.number
    assert_equal 600_000_00, claim.contract_works_cents
    assert_equal 60_000_00, claim.variations_cents
    assert_equal 660_000_00, claim.contract_total_cents
    assert_equal 330_000_00, claim.claimed_to_date_cents
    assert_equal 0, claim.previously_approved_cents
    assert_equal 330_000_00, claim.this_month_claim_cents
    assert_equal 2, claim.lines.count
    assert_redirected_to project_progress_claim_path(@project, claim)

    draft_forecast = CashFlowForecast.new(@project.reload).call
    assert_not draft_forecast.progress_claims?, "a draft does not affect the forecast"
    assert_equal 660_000_00, draft_forecast.forecast_total_cents

    patch project_progress_claim_path(@project, claim), params: {
      progress_claim: { number: "1", reference_date: "2027-03-31", payment_due_on: "2027-04-21" },
      lines: line_params(trade_amount: "450000", variation_amount: "30000")
    }
    assert_redirected_to project_progress_claim_path(@project, claim)
    claim.reload
    assert_equal 480_000_00, claim.claimed_to_date_cents
    assert_equal 480_000_00, claim.this_month_claim_cents

    post issue_project_progress_claim_path(@project, claim)
    assert_redirected_to project_progress_claim_path(@project, claim)
    claim.reload
    assert claim.confirmed?
    assert claim.issued?
    assert_equal "Issued", claim.status_label
    issued_forecast = CashFlowForecast.new(@project.reload).call
    assert issued_forecast.progress_claims?
    assert_equal 660_000_00, issued_forecast.forecast_total_cents, "the trade total is preserved after issuing"

    get document_project_progress_claim_path(@project, claim)
    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert response.body.start_with?("%PDF")
  end

  test "the next claim pre-fills claimed-to-date percentages from the previous issued claim" do
    sign_in_as @member
    post generate_project_progress_claims_path(@project), params: {
      progress_claim: { number: "1", reference_date: "2027-03-31", payment_due_on: "2027-04-21" },
      lines: line_params(trade_amount: "240000")
    }
    first = @flow.progress_claims.sole
    post issue_project_progress_claim_path(@project, first)
    assert first.reload.confirmed?

    get new_project_progress_claim_path(@project)
    assert_response :success
    assert_select "input[name='progress_claim[number]'][value='2']"
    assert_select "input[name='lines[#{@trade.id}][this_month_claim]']"

    post generate_project_progress_claims_path(@project), params: {
      progress_claim: { number: "2", reference_date: "2027-04-30", payment_due_on: "2027-05-21" },
      lines: line_params(trade_amount: "60000")
    }
    second = @flow.progress_claims.order(:id).last
    assert_equal 240_000_00, second.previously_approved_cents
    assert_equal 60_000_00, second.this_month_claim_cents
  end

  test "invalid or duplicate claims are refused and issued claims are locked" do
    sign_in_as @member
    post generate_project_progress_claims_path(@project), params: {
      progress_claim: { number: "1", reference_date: "2027-03-31", payment_due_on: "2027-04-21" },
      lines: { @trade.id.to_s => { this_month_claim: "not a number" }, "variation-#{@variation.id}" => { this_month_claim: "0" } }
    }
    assert_response :unprocessable_entity
    assert_empty @flow.progress_claims

    post generate_project_progress_claims_path(@project), params: {
      progress_claim: { number: "1", reference_date: "2027-03-31", payment_due_on: "2027-04-21" },
      lines: line_params(trade_amount: "10000")
    }
    claim = @flow.progress_claims.sole
    post generate_project_progress_claims_path(@project), params: {
      progress_claim: { number: "1", reference_date: "2027-04-30", payment_due_on: "2027-05-21" },
      lines: line_params(trade_amount: "10000")
    }
    assert_response :unprocessable_entity

    post issue_project_progress_claim_path(@project, claim)
    get edit_project_progress_claim_path(@project, claim)
    assert_redirected_to project_progress_claim_path(@project, claim)
    patch project_progress_claim_path(@project, claim), params: {
      progress_claim: { number: "1" }, lines: line_params(trade_amount: "20000")
    }
    assert_redirected_to project_progress_claim_path(@project, claim)
    assert_equal 10_000_00, claim.reload.this_month_claim_cents
  end

  test "clients see only submitted claims and cannot create, confirm or remove them" do
    client = @org.users.create!(username: "claim_client_#{SecureRandom.hex(3)}",
                                email: "claim_client_#{SecureRandom.hex(3)}@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    @flow.cash_flow_shares.create!(user: client)
    sign_in_as @member
    post generate_project_progress_claims_path(@project), params: {
      progress_claim: { number: "1", reference_date: "2027-03-31", payment_due_on: "2027-04-21" },
      lines: line_params(trade_amount: "10000")
    }
    claim = @flow.progress_claims.sole
    get project_progress_claim_path(@project, claim)
    assert_response :success
    assert_select "body", text: /Submitting to:/
    assert_select "body", text: /#{Regexp.escape(client.username)}/

    sign_in_as client
    get new_project_progress_claim_path(@project)
    assert_redirected_to project_payment_certificates_path(@project, anchor: "progress-claims")
    post generate_project_progress_claims_path(@project), params: {
      progress_claim: { number: "2", reference_date: "2027-04-30", payment_due_on: "2027-05-21" },
      lines: line_params(trade_amount: "20000")
    }
    assert_redirected_to project_payment_certificates_path(@project, anchor: "progress-claims")
    assert_equal 1, @flow.progress_claims.count

    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "form[action=?]", project_progress_claims_path(@project), count: 0
    assert_select "a[href=?]", project_progress_claim_path(@project, claim), count: 0

    get project_progress_claim_path(@project, claim)
    assert_redirected_to project_payment_certificates_path(@project, anchor: "progress-claims")
    get document_project_progress_claim_path(@project, claim)
    assert_redirected_to project_payment_certificates_path(@project, anchor: "progress-claims")
    post confirm_project_progress_claim_path(@project, claim)
    assert_redirected_to project_payment_certificates_path(@project, anchor: "progress-claims")
    assert claim.reload.draft?, "a client cannot confirm a progress claim"

    sign_in_as @member
    post issue_project_progress_claim_path(@project, claim)
    assert_redirected_to project_progress_claim_path(@project, claim)
    assert_match(/submitted to #{Regexp.escape(client.username)}/, flash[:notice])
    assert claim.reload.issued?

    sign_in_as client
    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "a[href=?]", project_progress_claim_path(@project, claim), text: /Progress Claim No\. 1/
    assert_select "form[action=?]", project_progress_claims_path(@project), count: 0
    assert_select "a[href=?]", new_project_progress_claim_path(@project), count: 0

    get project_progress_claim_path(@project, claim)
    assert_response :success
    assert_select "h1", text: "Progress Claim No. 1"
    assert_select "button", text: "Submit to client", count: 0
    assert_select "button", text: "Remove claim", count: 0

    assert_no_difference -> { ProgressClaim.count } do
      delete project_progress_claim_path(@project, claim)
    end
    assert_redirected_to project_payment_certificates_path(@project, anchor: "progress-claims")
    assert_match(/Clients have read-only access/, flash[:alert])

    get document_project_progress_claim_path(@project, claim)
    assert_response :success
    assert_equal "application/pdf", response.media_type
  end
  test "claim amounts pre-fill from the Summary forecast column for the claim month" do
    travel_to Date.new(2027, 3, 15) do
      sign_in_as @member
      get new_project_progress_claim_path(@project)
      assert_response :success
      # Trade: 600k over Jan-Dec = 50k in March; variation: 60k in March.
      assert_select "input[name='lines[#{@trade.id}][this_month_claim]'][value='50000.00']"
      assert_select "input[name='lines[variation-#{@variation.id}][this_month_claim]'][value='60000.00']"
    end
  end
  test "clients submit a payment certificate against a specific submitted claim and both sides see the history" do
    client = @org.users.create!(username: "cert_client_#{SecureRandom.hex(3)}",
                                email: "cert_client_#{SecureRandom.hex(3)}@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    @client_share = @flow.cash_flow_shares.create!(user: client)
    sign_in_as @member
    post generate_project_progress_claims_path(@project), params: {
      progress_claim: { number: "11", reference_date: "2026-12-31", payment_due_on: "2027-01-21" },
      lines: line_params(trade_amount: "10000")
    }
    claim = @flow.progress_claims.sole
    post issue_project_progress_claim_path(@project, claim)
    assert claim.reload.issued?

    sign_in_as client
    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "select[name='progress_claim_id'] option[value='#{claim.id}']", text: "Progress Claim No. 11"

    get project_progress_claim_path(@project, claim)
    assert_response :success
    assert_select "#payment-certificate", text: /Submitting to/
    assert_select "#payment-certificate", text: /#{Regexp.escape(@member.username)}/
    assert_select "#payment-certificate", text: /#{Regexp.escape(@org.name)}/
    assert_select "form[action=?]", project_payment_certificates_path(@project)
    assert_select "input[type=hidden][name='progress_claim_id'][value='#{claim.id}']"
    assert_select "input[type=file][name='document'][accept='.pdf']"

    fixture_text = File.read(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"))
    PaymentCertificateImporter.stub(:pdf_text, fixture_text) do
      post project_payment_certificates_path(@project), params: {
        progress_claim_id: claim.id,
        document: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"),
                                               "application/pdf",
                                               original_filename: "Payment Schedule 11.pdf")
      }
    end
    certificate = @flow.payment_certificates.sole
    assert_equal claim, certificate.progress_claim
    assert certificate.draft?
    assert_equal client, certificate.imported_by
    assert_redirected_to project_payment_certificate_path(@project, certificate)
    assert_match(/against Progress Claim No\. 11/, flash[:notice])

    get project_payment_certificate_path(@project, certificate)
    assert_response :success
    assert_select "div", text: /Submitted in response to\s+Progress Claim No\. 11/m
    assert_select "a[href=?]", project_progress_claim_path(@project, claim)

    get project_progress_claim_path(@project, claim)
    assert_response :success
    assert_select "#payment-certificate", text: /Payment Schedule No\. 11/
    assert_select "#payment-certificate", text: /draft — awaiting confirmation/
    assert_select "#payment-certificate", text: /cert_client/

    post confirm_project_payment_certificate_path(@project, certificate)
    assert certificate.reload.confirmed?
    assert claim.reload.certified?
    assert_equal certificate, claim.certified_by_certificate

    get project_progress_claim_path(@project, claim)
    assert_response :success
    assert_select "#payment-certificate", text: /confirmed/

    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "h2", text: "Payment certificate history"
    assert_select "td", text: /submitted for claim/

    sign_in_as @member
    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "h2", text: "Progress claim history"
    assert_select "h2", text: "Payment certificate history"
    assert_select "td", text: /submitted for claim/
    get project_progress_claim_path(@project, claim)
    assert_response :success
    assert_select "#payment-certificate", text: /confirmed/
  end
end
