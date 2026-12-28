# frozen_string_literal: true

require "test_helper"

# Uploaded source documents are kept against their import / certificate and served
# through the guarded file proxy, and a multi-file import is all-or-nothing.
class ImportFilesTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = Project.create!(organization: @org, name: "Files #{SecureRandom.hex(3)}", currency: "AUD")
    sign_in_as @admin
  end

  def workbook_rows
    [
      [ "", "ID", "ITEM", "AMOUNT", Date.new(2027, 1, 1), Date.new(2027, 2, 1) ],
      [ "", "", "Structure", nil, nil, nil ],
      [ "", "1", "Formwork", 100.0, 50.0, 50.0 ]
    ]
  end

  def upload_workbook(with_programme: false)
    rows = workbook_rows
    TradeStructureImporter.stub(:from_xlsx, ->(_path, project:) {
      importer = TradeStructureImporter.new(project: project)
      importer.import(rows)
      importer
    }) do
      params = {
        workbook: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"),
                                               "application/octet-stream", original_filename: "cashflow.xlsx")
      }
      if with_programme
        params[:programme] = Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"),
                                                          "text/xml", original_filename: "programme.xml")
      end
      post import_project_path(@project), params: params
    end
  end

  test "the workbook is kept on the import record and served through the guarded proxy" do
    upload_workbook
    assert_redirected_to project_imports_path(@project)

    import = @project.imports.latest_first.first
    assert import.workbook.attached?
    assert_equal "cashflow.xlsx", import.workbook.filename.to_s

    get rails_storage_proxy_path(import.workbook)
    assert_response :success
    assert_equal File.binread(Rails.root.join("test/fixtures/files/test.txt")), response.body

    get project_imports_path(@project)
    assert_response :success
    assert_select "a[href=?]", rails_storage_proxy_path(import.workbook), text: "cashflow.xlsx"
  end

  test "the programme is kept on the import record and linked from the import report" do
    post import_project_path(@project), params: {
      programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"),
                                              "text/xml", original_filename: "programme.xml")
    }
    assert_redirected_to project_imports_path(@project)

    import = @project.imports.latest_first.first
    assert import.programme.attached?
    assert_equal "programme.xml", import.programme.filename.to_s

    get rails_storage_proxy_path(import.programme)
    assert_response :success
    assert_includes response.body, "<Project", "the programme XML itself"

    get project_imports_path(@project)
    assert_response :success
    assert_select "a[href=?]", rails_storage_proxy_path(import.programme), text: "programme.xml"
  end

  test "the payment schedule PDF is kept on the certificate and linked from it" do
    text = File.read(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"))
    PaymentCertificateImporter.stub(:pdf_text, text) do
      post project_payment_certificates_path(@project), params: {
        document: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/payment-schedule-11.txt"),
                                               "application/pdf",
                                               original_filename: "Kyabra St - Payment Schedule November 26.pdf")
      }
    end

    certificate = @project.payment_certificates.sole
    assert certificate.document.attached?
    assert_equal "Kyabra St - Payment Schedule November 26.pdf", certificate.document.filename.to_s

    get rails_storage_proxy_path(certificate.document)
    assert_response :success
    assert_equal text, response.body

    get project_payment_certificate_path(@project, certificate)
    assert_response :success
    assert_select "a[href=?]", rails_storage_proxy_path(certificate.document), text: /View the original PDF/
  end

  test "project files are only for people who can open the project" do
    upload_workbook
    blob_path = rails_storage_proxy_path(@project.imports.latest_first.first.workbook)

    member = users(:verified_user)
    sign_in_as member
    get blob_path
    assert_response :not_found

    @project.project_memberships.create!(user: member)
    sign_in_as member
    get blob_path
    assert_response :not_found

    @project.imports.latest_first.first.cash_flow.cash_flow_shares.create!(user: member)
    sign_in_as member
    get blob_path
    assert_response :success

    globex = organizations(:globex)
    other_admin = globex.users.create!(username: "globex_admin", email: "globex_admin@example.com",
                                       password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :admin)
    sign_in_as other_admin
    get blob_path
    assert_response :not_found
  end

  test "the platform super admin can open a project file and it is recorded on the organization's trail" do
    upload_workbook
    blob_path = rails_storage_proxy_path(@project.imports.latest_first.first.workbook)

    sign_in_as users(:super_admin_user)
    get blob_path
    assert_response :success

    assert AuditEvent.exists?(kind: "support_access", auditable_type: "Organization", auditable_id: @org.id)
  end

  test "a multi-file import that fails on the programme rolls the workbook back too" do
    TradeStructureImporter.stub(:from_xlsx, ->(_path, project:) {
      importer = TradeStructureImporter.new(project: project)
      importer.import(workbook_rows)
      importer
    }) do
      ProgrammeImport.stub(:from_file, ->(*) { raise "bad programme" }) do
        post import_project_path(@project), params: {
          workbook: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"),
                                                 "application/octet-stream", original_filename: "cashflow.xlsx"),
          programme: Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/programme.xml"),
                                                  "text/xml", original_filename: "programme.xml")
        }
      end
    end

    assert_redirected_to project_imports_path(@project)
    assert_match(/could not be read/, flash[:alert])
    assert_equal 0, @project.reload.trades.count, "the workbook's trades are rolled back"
    assert_equal 0, @project.project_periods.count, "its month buckets are rolled back"
    assert_equal 0, @project.imports.count, "no import report is recorded"
  end

  test "a trade edit with an unreadable amount changes nothing" do
    project = Project.create!(organization: @org, name: "Atomic #{SecureRandom.hex(3)}", currency: "AUD")
    discipline = project.trade_disciplines.find_by!(code: "structure")
    trade = discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                      finishes_on: Date.new(2027, 4, 30))
    trade.set_cost!(amount_cents: 100_000_00, spread: "even")

    patch project_trade_path(project, trade), params: {
      trade: { trade_discipline_id: discipline.id, name: "Renamed Formwork",
               starts_on: "2027-01-04", finishes_on: "2027-04-30", amount: "not a number", spread: "even" }
    }

    assert_response :unprocessable_entity
    assert_select "li", text: /amount could not be read/
    trade.reload
    assert_equal "Formwork", trade.name, "the rename is rolled back with the failed cost"
    assert_equal 100_000_00, trade.total_cents
    assert_equal 4, trade.trade_costs.count
  end

  test "a new trade with an unreadable amount is not created" do
    project = Project.create!(organization: @org, name: "Atomic new #{SecureRandom.hex(3)}", currency: "AUD")
    discipline = project.trade_disciplines.find_by!(code: "structure")

    assert_no_difference -> { Trade.count } do
      post project_trades_path(project), params: {
        trade: { trade_discipline_id: discipline.id, name: "Bad trade", starts_on: "2027-01-04",
                 finishes_on: "2027-04-30", amount: "oops", spread: "even" }
      }
    end

    assert_response :unprocessable_entity
    assert_equal 0, project.trades.count
  end
end
