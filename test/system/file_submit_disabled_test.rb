# frozen_string_literal: true

require "application_system_test_case"

# A file-upload form's submit button stays disabled until a file is chosen, so
# pressing it with nothing selected cannot come back as an error.
class FileSubmitDisabledTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "File submit test", client_name: "Sample Client", currency: "AUD")
  end

  teardown do
    @project&.destroy
  end

  test "the payment schedule import button stays disabled until a PDF is chosen" do
    sign_in_as(@admin)
    visit project_payment_certificates_path(@project)

    assert_button "Import payment certificate", disabled: true

    attach_file "Payment certificate (PDF)", Rails.root.join("test/fixtures/files/payment-schedule-11.txt")

    assert_button "Import payment certificate", disabled: false
  end

  test "the project import button stays disabled until a file is chosen" do
    sign_in_as(@admin)
    visit project_imports_path(@project)

    assert_button "Import", disabled: true

    attach_file "Choose workbook file", Rails.root.join("test/fixtures/files/programme.xml")
    assert_button "Import", disabled: false
  end
end
