# frozen_string_literal: true

require "test_helper"

# The Imports page shows the current workbook and programme files even when they
# arrived in separate imports (e.g. the first-cash-flow setup wizard), with links
# to the stored files.
class ProjectImportFilesTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Import files #{SecureRandom.hex(3)}", currency: "AUD")
  end

  def attach_import(filename:, kind:)
    import = @project.imports.create!(
      imported_by: @admin, workbook_filename: (kind == :workbook ? filename : nil),
      programme_filename: (kind == :programme ? filename : nil),
      trades: kind == :workbook ? 3 : 0, activities: kind == :programme ? 5 : 0,
      dated_trades: 0, total_trades: 3, unlinked_activities: 0, unmatched_trades: [], total_cents: 0
    )
    import.public_send(kind).attach(
      io: File.open(Rails.root.join("test/fixtures/files/test.txt")),
      filename: filename, content_type: "application/octet-stream"
    )
    import
  end

  test "the current workbook and programme files show even when imported separately" do
    sign_in_as @admin
    workbook_import = attach_import(filename: "cash-flow-budget.xlsx", kind: :workbook)
    programme_import = attach_import(filename: "programme.pdf", kind: :programme)

    get project_imports_path(@project)
    assert_response :success

    assert_select "#cash-flow-files h2", text: /Files used to create this cash flow/
    assert_select "#cash-flow-files [data-source-file='workbook']", text: /cash-flow-budget\.xlsx/
    assert_select "#cash-flow-files [data-source-file='programme']", text: /programme\.pdf/
    assert_select "#cash-flow-files a[href=?]", rails_storage_proxy_path(workbook_import.workbook), text: "cash-flow-budget.xlsx"
    assert_select "#cash-flow-files a[href=?]", rails_storage_proxy_path(programme_import.programme), text: "programme.pdf"

    # A later re-import of only one kind keeps the other kind's latest file visible.
    newer_workbook = attach_import(filename: "cash-flow-budget-v2.xlsx", kind: :workbook)
    get project_imports_path(@project)
    assert_response :success
    assert_select "#cash-flow-files [data-source-file='workbook']", text: /cash-flow-budget-v2\.xlsx/
    assert_select "#cash-flow-files [data-source-file='workbook']", text: /cash-flow-budget\.xlsx/, count: 0
    assert_select "#cash-flow-files [data-source-file='programme']", text: /programme\.pdf/
    assert_select "#cash-flow-files a[href=?]", rails_storage_proxy_path(newer_workbook.workbook)
  end

  test "a project with no imports says there are no files yet" do
    sign_in_as @admin
    get project_imports_path(@project)
    assert_response :success
    assert_select "#cash-flow-files", count: 0
    assert_match(/Nothing has been imported yet/, response.body)
  end
end
