# frozen_string_literal: true

require "test_helper"

# The Client role: created and shared projects like a member, but read-only inside
# them — except payment certificates, which a client uploads, reviews and confirms
# (and discards while still their own draft).
class ClientRoleTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Client job #{SecureRandom.hex(3)}", client_name: "Principal",
                                     currency: "AUD")
    @other = @org.projects.create!(name: "Hidden job #{SecureRandom.hex(3)}", currency: "AUD")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @concrete = @structure.trades.create!(name: "Concrete Works", starts_on: Date.new(2026, 9, 1),
                                          finishes_on: Date.new(2028, 6, 30))
    @concrete.set_cost!(amount_cents: 371_104_691)
    @precast = @structure.trades.create!(name: "Precast", starts_on: Date.new(2026, 11, 1),
                                         finishes_on: Date.new(2027, 7, 31))
    @precast.set_cost!(amount_cents: 34_514_071)
    @activity = @project.activities.create!(name: "Precast panels", starts_on: Date.new(2026, 11, 2),
                                            finishes_on: Date.new(2027, 3, 31), position: 1)
    @default_flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced")

    @client = @org.users.create!(username: "principal_client", email: "client@example.com",
                                 password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*",
                                 role: :client)
    @client.project_memberships.create!(project: @project)
    @default_flow.cash_flow_shares.create!(user: @client)
  end

  def fixture_text
    File.read(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"))
  end

  def upload_certificate(user: @client)
    sign_in_as user
    PaymentCertificateImporter.stub(:pdf_text, fixture_text) do
      post project_payment_certificates_path(@project), params: {
        document: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"),
                                               "application/pdf",
                                               original_filename: "Kyabra St - Payment Schedule November 26.pdf")
      }
    end
    @project.payment_certificates.latest_first.first
  end

  # --- admin side: creating and sharing a client ----------------------------

  test "an admin creates and invites clients and shares projects with them" do
    sign_in_as @admin

    get new_admin_user_path
    assert_response :success
    assert_select "select[name='user[role]'] option[value=client]", text: "Client"

    post admin_users_path, params: { user: {
      username: "client_new", email: "client_new@example.com", role: "client",
      password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*",
      project_ids: [ @project.id, "" ]
    } }
    created = @org.users.find_by!(username: "client_new")
    assert created.client?
    assert_equal [ @project.id ], created.project_memberships.pluck(:project_id)

    assert_emails 1 do
      post admin_invitations_path, params: { user: { email: "invited_client@example.com", role: "client" } }
    end
    invited = @org.users.find_by!(email: "invited_client@example.com")
    assert invited.client?
    assert invited.invited?

    patch project_access_admin_user_path(@client), params: { project_ids: [ @project.id, @other.id, "" ] }
    assert_redirected_to admin_user_path(@client)
    assert_equal [ @project.id, @other.id ].sort, @client.project_memberships.pluck(:project_id).sort

    get admin_user_path(@client)
    assert_response :success
    assert_select "h2", text: /Project access/
    assert_select "p", text: /view the projects shared with them read-only/

    get admin_users_path, params: { role: "client" }
    assert_response :success
    assert_select "a", text: @client.username
  end

  # --- the client's read-only project ---------------------------------------

  test "a client lands in the shared project and sees the read-only overview" do
    sign_in_as @client

    assert_redirected_to projects_path
    follow_redirect!
    assert_response :success
    assert_select "a[href=?]", project_path(@project), text: @project.name
    assert_select "a[href=?]", new_project_cash_flow_path(@project), count: 0
    assert_select "a[href=?]", edit_project_path(@project), count: 0

    get cash_flow_view_path(@project)
    assert_response :success
    # Read-only: no editing controls are rendered.
    assert_select "a[href=?]", new_project_trade_path(@project), count: 0
    assert_select "a[href=?]", edit_project_cash_flow_path(@project, @project.default_cash_flow), count: 0
    assert_select "form[action=?]", project_delays_path(@project), count: 0
    assert_select "form[action=?]", import_project_path(@project), count: 0
    assert_select "section#import a[href=?]", project_imports_path(@project), text: /View import report/
    # …but the forecast, delays, trade structure, certificates and reports are all there.
    assert_select "section#cash-by-month", count: 1
    assert_select "a[href=?]", project_trade_disciplines_path(@project), minimum: 1
    assert_select "a[href=?]", summary_project_cash_flow_path(@project, @project.default_cash_flow), text: "Summary"
    assert_select "a[href=?]", project_payment_certificates_path(@project), minimum: 1
    assert_select "a[href=?]", reporting_project_path(@project), text: "Reporting"

    # With one shared project the list skips itself; with two, both are listed.
    second = @org.projects.create!(name: "Second shared #{SecureRandom.hex(3)}", currency: "AUD")
    @client.project_memberships.create!(project: second)
    get projects_path
    assert_response :success
    assert_select "a[href=?]", project_path(@project), text: @project.name
    assert_select "a[href=?]", project_path(second)
    assert_select "a[href=?]", project_path(@other), count: 0
    assert_select "a[href=?]", new_project_path, count: 0
  end

  test "a client's top navigation shows Projects only" do
    sign_in_as @client
    get project_path(@project)
    assert_redirected_to summary_project_cash_flow_path(@project, @project.default_cash_flow)
    follow_redirect!

    assert_response :success
    assert_select "nav a[href=?]", projects_path, text: "Projects", count: 2 # desktop + mobile rows
    assert_select "nav a", text: "Trade disciplines", count: 0

    get cash_flow_view_path(@project)
    assert_select "main a[href=?]", project_trade_disciplines_path(@project), text: "Trade disciplines", minimum: 1
    assert_select "nav a", text: "Dashboard", count: 0
    assert_select "nav a", text: "Users", count: 0
    assert_select "nav a", text: "Activity", count: 0
    assert_select "nav a", text: "Settings", count: 0
  end

  test "a client reads the trade disciplines, a trade, the import report and the reports without editing controls" do
    sign_in_as @client

    get project_trade_disciplines_path(@project)
    assert_response :success
    assert_select "h1", text: /Trade disciplines/
    assert_select "a", text: "Add trade", count: 0
    assert_select "a", text: "Edit", count: 0
    assert_select "a[href=?]", project_trade_path(@project, @concrete), text: @concrete.name

    get project_trade_discipline_path(@project, @structure)
    assert_response :success
    assert_select "a", text: "Add trade", count: 0
    assert_select "a", text: "Edit", count: 0

    get project_trade_path(@project, @concrete)
    assert_response :success
    assert_select "h1", text: @concrete.name
    assert_select "a", text: "Edit trade", count: 0
    assert_select "form[action=?]", project_trade_delays_path(@project, @concrete), count: 0
    assert_select "form[action=?]", project_trade_activity_links_path(@project, @concrete), count: 0
    assert_select "form[action=?]", project_trade_activities_path(@project, @concrete), count: 0
    assert_select "a", text: "Edit", count: 0

    get project_imports_path(@project)
    assert_response :success
    assert_select "h1", text: /Import report/
    assert_select "form[action=?]", import_project_path(@project), count: 0
    assert_select "form[action=?]", match_trade_project_imports_path(@project), count: 0
    assert_select "form[action=?]", link_activity_project_imports_path(@project), count: 0
    assert_select "a", text: "Edit trade", count: 0

    get cash_flow_project_path(@project, format: :pdf)
    assert_response :success
    assert_equal "application/pdf", response.media_type

    get cash_flow_project_path(@project, format: :csv)
    assert_response :success
    assert_equal "text/csv", response.media_type
  end

  # --- payment certificates: the one write a client has ---------------------

  test "a client uploads a payment schedule, reviews it and confirms it into the forecast" do
    certificate = upload_certificate

    assert_redirected_to project_payment_certificate_path(@project, certificate)
    assert_match(/saved as a draft — review the report/, flash[:notice])
    assert certificate.draft?
    assert_equal @client, certificate.imported_by
    assert AuditEvent.exists?(auditable_type: "PaymentCertificate", auditable_id: certificate.id,
                              kind: "created", user_id: @client.id)

    follow_redirect!
    assert_select "h2", text: /Draft — review before importing/
    assert_select "button", text: "Confirm import"
    assert_select "button", text: "Discard draft" # their own draft

    post confirm_project_payment_certificate_path(@project, certificate)
    assert_redirected_to project_payment_certificate_path(@project, certificate)
    assert certificate.reload.confirmed?
    assert AuditEvent.exists?(auditable_type: "PaymentCertificate", auditable_id: certificate.id,
                              kind: "confirmed", user_id: @client.id)

    result = CashFlowForecast.new(@project.reload).call
    assert_equal certificate.contract_total_cents, result.forecast_total_cents

    get project_payment_certificates_path(@project)
    assert_response :success
    assert_select "form[action=?]", project_payment_certificates_path(@project), count: 1 # upload stays open
    assert_select "button", text: "Remove certificate", count: 0
  end

  test "a client cannot open the certificate PDF of a project not shared with them" do
    certificate = upload_certificate
    post confirm_project_payment_certificate_path(@project, certificate)
    proxy = rails_storage_proxy_path(certificate.document)

    @client.project_memberships.destroy_all
    sign_in_as @client
    get proxy
    assert_response :not_found
  end

  test "a client may discard the draft they uploaded" do
    certificate = upload_certificate

    assert_difference -> { PaymentCertificate.count }, -1 do
      delete project_payment_certificate_path(@project, certificate)
    end
    assert_redirected_to project_payment_certificates_path(@project)
    assert_match(/draft discarded/, flash[:notice])
  end

  test "a client cannot discard an admin's draft" do
    sign_in_as @admin
    PaymentCertificateImporter.stub(:pdf_text, fixture_text) do
      post project_payment_certificates_path(@project), params: {
        document: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"),
                                               "application/pdf",
                                               original_filename: "Kyabra St - Payment Schedule November 26.pdf")
      }
    end
    certificate = @project.payment_certificates.latest_first.first
    assert_equal @admin, certificate.imported_by

    sign_in_as @client
    assert_no_difference -> { PaymentCertificate.count } do
      delete project_payment_certificate_path(@project, certificate)
    end
    assert_redirected_to project_payment_certificate_path(@project, certificate)
    assert_match(/Only an organization admin can remove/, flash[:alert])
  end

  test "a client cannot remove a confirmed certificate" do
    certificate = upload_certificate
    post confirm_project_payment_certificate_path(@project, certificate)

    get project_payment_certificate_path(@project, certificate)
    assert_select "button", text: "Remove certificate", count: 0

    assert_no_difference -> { PaymentCertificate.count } do
      delete project_payment_certificate_path(@project, certificate)
    end
    assert_match(/Only an organization admin can remove/, flash[:alert])
  end

  # --- writes are refused, not just hidden ----------------------------------

  test "a client is refused every project-changing action" do
    sign_in_as @client
    @default_flow.update!(forecast_stance: "balanced")

    patch project_path(@project), params: { project: { name: "Renamed by client" } }
    assert_redirected_to project_path(@project)
    assert_match(/read-only/, flash[:alert])
    assert_not_equal "Renamed by client", @project.reload.name

    get edit_project_path(@project)
    assert_redirected_to project_path(@project)

    post import_project_path(@project), params: {
      workbook: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "text/plain")
    }
    assert_redirected_to project_path(@project)

    assert_no_difference -> { Trade.count } do
      post project_trades_path(@project), params: { trade: {
        trade_discipline_id: @structure.id, name: "Client trade",
        starts_on: "2027-01-04", finishes_on: "2027-03-31", amount: "10,000", spread: "even"
      } }
    end
    assert_redirected_to project_path(@project)

    get new_project_trade_path(@project)
    assert_redirected_to project_path(@project)
    get edit_project_trade_path(@project, @concrete)
    assert_redirected_to project_path(@project)

    assert_no_difference -> { Trade.count } do
      delete project_trade_path(@project, @precast)
    end
    assert_redirected_to project_path(@project)

    assert_no_difference -> { ProjectDelay.count } do
      post project_delays_path(@project), params: {
        project_delay: { kind: "weather", label: "Rain", starts_on: "2027-02-01",
                         finishes_on: "2027-02-05", days_lost: 3, scope: "project", method: "stretch" }
      }
    end
    assert_redirected_to project_path(@project)

    assert_no_difference -> { ProjectDelay.count } do
      post project_trade_delays_path(@project, @concrete), params: {
        project_delay: { kind: "weather", label: "Rain", starts_on: "2027-02-01",
                         finishes_on: "2027-02-05", days_lost: 3, method: "stretch" }
      }
    end
    assert_redirected_to project_path(@project)

    assert_no_difference -> { ActivityLink.count } do
      post project_trade_activity_links_path(@project, @concrete), params: { activity_id: @activity.id }
    end
    assert_redirected_to project_path(@project)

    assert_no_difference -> { TradeActivity.count } do
      post project_trade_activities_path(@project, @concrete), params: {
        trade_activity: { name: "Client activity", amount: "1,000", starts_on: "2027-01-01",
                          finishes_on: "2027-01-31", spread: "even" }
      }
    end
    assert_redirected_to project_path(@project)

    post match_trade_project_imports_path(@project), params: { trade_id: @concrete.id, activity_pattern: "precast" }
    assert_redirected_to project_path(@project)
    assert_nil @concrete.reload.activity_pattern

    post link_activity_project_imports_path(@project), params: { activity_id: @activity.id, trade_id: @concrete.id }
    assert_redirected_to project_path(@project)
    assert_equal 0, @concrete.activity_links.count

    assert_no_difference -> { Trade.count } do
      post project_trades_path(@project), params: { trade: {
        trade_discipline_id: @structure.id, name: "Another client trade"
      } }
    end
  end

  test "a client is kept out of the admin area and unshared projects" do
    sign_in_as @client

    get admin_users_path
    assert_redirected_to root_path
    get admin_dashboard_path
    assert_redirected_to root_path
    get new_project_path
    assert_redirected_to projects_path

    get project_path(@other)
    assert_response :not_found
    get project_trade_disciplines_path(@other)
    assert_response :not_found

    patch project_access_admin_user_path(@client), params: { project_ids: [ @other.id ] }
    assert_redirected_to root_path
    assert_equal [ @project.id ], @client.project_memberships.reload.pluck(:project_id)
  end

  test "a client with no shared project lands on their account" do
    @client.project_memberships.destroy_all
    sign_in_as @client

    assert_redirected_to edit_user_path
    follow_redirect!
    assert_response :success
    assert_select "span", text: "Client"
  end

  # --- account: same emailed-link password flow as a member ------------------

  test "a client changes password by emailed link, not from a form" do
    ActionMailer::Base.deliveries.clear
    sign_in_as @client

    get edit_user_path
    assert_response :success
    assert_select "form[action=?] button", link_password_path, text: "Email me a link"
    assert_select "a[href=?]", edit_password_path, count: 0

    get edit_password_path
    assert_redirected_to edit_user_path
    assert_match(/emailed link/i, flash[:alert])

    assert_emails 1 do
      post link_password_path
    end
    assert_redirected_to edit_user_path
    assert_equal [ @client.email ], ActionMailer::Base.deliveries.last.to
  end
end
