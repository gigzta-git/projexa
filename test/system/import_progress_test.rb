# frozen_string_literal: true

require "application_system_test_case"

# Import feedback: pressing Import must show that Projexa is working straight away,
# and must not be pressed twice.
class ImportProgressTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Progress Test", client_name: "Binah", currency: "AUD")
  end

  teardown do
    @project&.destroy
  end

  test "pressing Import locks the button and shows the working bar immediately" do
    sign_in_as(@admin)
    visit project_imports_path(@project)
    attach_file "Programme (.pdf or .xml)", Rails.root.join("test/fixtures/files/programme.xml")
    hold_the_form # keep the browser on the page: the busy state is what is under test

    click_button "Import"

    assert_selector "[role='progressbar']", visible: true
    assert_text "Projexa is reading the workbook and the programme"
    assert_button "Importing…", disabled: true
    assert_no_button "Import"
    assert_equal 0, @project.trades.count
  end

  test "a second submit while the import runs is refused" do
    sign_in_as(@admin)
    visit project_imports_path(@project)
    attach_file "Programme (.pdf or .xml)", Rails.root.join("test/fixtures/files/programme.xml")
    hold_the_form

    click_button "Import"
    assert_selector "[role='progressbar']", visible: true

    # Dispatch a non-bubbling submit straight at the form, the way a queued script would.
    prevented = page.evaluate_script(<<~JS)
      (() => {
        const form = document.querySelector("form[data-controller~='import-progress']")
        const event = new Event("submit", { cancelable: true })
        form.dispatchEvent(event)
        return event.defaultPrevented
      })()
    JS

    assert prevented, "a second submit while the import is running must be cancelled"
  end

  test "the bar clears when the request never reaches the server" do
    sign_in_as(@admin)
    visit project_imports_path(@project)
    attach_file "Programme (.pdf or .xml)", Rails.root.join("test/fixtures/files/programme.xml")
    hold_the_form

    click_button "Import"
    assert_selector "[role='progressbar']", visible: true

    page.execute_script("document.dispatchEvent(new CustomEvent('turbo:fetch-request-error'))")

    assert_no_selector "[role='progressbar']", visible: true
    assert_button "Import", disabled: false
  end

  test "a real import completes and shows the report" do
    sign_in_as(@admin)
    visit project_imports_path(@project)

    attach_file "Programme (.pdf or .xml)", Rails.root.join("test/fixtures/files/programme.xml")
    click_button "Import"

    assert_text "5 activities saved — import the cash flow workbook and the trades will be dated from it"
    assert_equal 5, @project.activities.count
    assert_no_selector "[role='progressbar']", visible: true
    assert_text "Import report"
    # Back on a fresh page with no file chosen, the button waits for a file again.
    assert_button "Import", disabled: true
  end

  # Stop the submit event at the Import panel, after the form's own handler has run
  # and before Turbo at the document sees it: the controller's lock/show happens, the
  # browser does not navigate, so the busy state can be asserted without a race.
  def hold_the_form
    page.execute_script(<<~JS)
      document.querySelector("form[data-controller~='import-progress']").closest("section")
        .addEventListener("submit", (event) => { event.preventDefault(); event.stopPropagation() })
    JS
  end
end
