# frozen_string_literal: true

require "application_system_test_case"

# A project row on the Projects list expands and collapses its cash flows in place.
class ProjectsCashFlowsDisclosureTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Expand list #{SecureRandom.hex(3)}", currency: "AUD")
    @other = @org.projects.create!(name: "Other expand list #{SecureRandom.hex(3)}", currency: "AUD")
    @project.cash_flows.create!(name: "Baseline", forecast_stance: "balanced", default: true)
    @project.cash_flows.create!(name: "Conservative case", forecast_stance: "conservative")
  end

  teardown do
    @project&.destroy
    @other&.destroy
  end

  test "expanding and collapsing a project's cash flows" do
    sign_in_as @admin
    visit projects_path

    panel = "#project-cash-flows-#{@project.id}"
    button = "button[aria-controls='project-cash-flows-#{@project.id}']"
    assert_selector panel, visible: :visible
    assert_selector "#project-cash-flows-#{@other.id}", visible: :visible
    assert_selector "#{button}[aria-expanded='true']"
    assert_selector "#{button}[aria-label='Hide cash flows for #{@project.name}']"
    assert_selector "#{panel} li", text: /Baseline/
    assert_selector "#{panel} li", text: /Conservative case/
    assert_selector "#{panel} li", text: /default/
    assert_selector "#{panel} li a", text: "Open"
    assert_selector "#{panel} li a", text: "Edit"
    assert_selector "#{panel} li button", text: "Make default"
    assert_selector "#{panel} li a", text: "Delete cash flow"

    find(button).click
    assert_selector panel, visible: :hidden
    assert_selector "#{button}[aria-expanded='false']"
    assert_selector "#{button}[aria-label='Show cash flows for #{@project.name}']"

    find(button).click
    assert_selector panel, visible: :visible
    assert_selector "#{button}[aria-expanded='true']"
    assert_selector "#{button}[aria-label='Hide cash flows for #{@project.name}']"

    metrics = page.evaluate_script(<<~JS)
      (() => {
        const panel = document.querySelector("#{panel}")
        return [...panel.querySelectorAll("li")].map((li) => {
          const rects = {}
          for (const el of li.querySelectorAll("a, button")) {
            const text = el.textContent.trim()
            if (["Open", "Share", "Edit", "Delete cash flow"].includes(text)) {
              const r = el.getBoundingClientRect()
              rects[text] = { left: r.left, top: r.top, height: r.height }
            }
          }
          return rects
        })
      })()
    JS
    assert_equal 2, metrics.length
    metrics.each do |row|
      base = row["Open"]
      %w[Share Edit Delete].each do |name|
        label = name == "Delete" ? "Delete cash flow" : name
        assert_in_delta base["top"], row[label]["top"], 1.0,
                        "#{label} should line up with the other actions"
        assert_in_delta base["height"], row[label]["height"], 1.0,
                        "#{label} should have the same button height"
      end
    end
    assert_in_delta metrics[0]["Open"]["left"], metrics[1]["Open"]["left"], 1.0,
                    "both rows' action groups should align on the right"
  end

  test "clicking the project row expands and collapses its cash flows" do
    sign_in_as @admin
    visit projects_path

    panel = "#project-cash-flows-#{@project.id}"
    button = "button[aria-controls='project-cash-flows-#{@project.id}']"
    assert_selector panel, visible: :visible
    assert_selector "tr.project-row.project-row-expanded", text: @project.name

    row = find("tr.project-row", text: @project.name)
    row.find("td.project-row-text", match: :first).click
    assert_selector panel, visible: :hidden
    assert_no_selector "tr.project-row.project-row-expanded", text: @project.name
    assert_selector "#{button}[aria-expanded='false']"

    row.find("td.project-row-text", match: :first).click
    assert_selector panel, visible: :visible
    assert_selector "tr.project-row.project-row-expanded", text: @project.name
    assert_selector "#{button}[aria-expanded='true']"
  end

  test "a project with no cash flows shows its empty note by default" do
    sign_in_as @admin
    visit projects_path

    panel = "#project-cash-flows-#{@other.id}"
    assert_selector panel, visible: :visible
    assert_selector panel, text: /No cash flows yet/
    assert_selector "#{panel} a", text: "Create your first cash flow"
  end

  test "cash flow row actions use icon-only buttons on mobile" do
    sign_in_as @admin

    resize_to(390, 800) do
      visit projects_path(open: @project.id)
      panel = "#project-cash-flows-#{@project.id}"

      open_button = "#{panel} li a[aria-label='Open Baseline']"
      assert_selector open_button, visible: :visible
      assert_selector "#{open_button} span", text: "Open", visible: :hidden
      assert_selector "#{open_button} svg", visible: :visible
      assert_selector "#{panel} li a[aria-label='Share Baseline']", visible: :visible
      assert_selector "#{panel} li a[aria-label='Edit Conservative case']", visible: :visible
      assert_selector "#{panel} li a[aria-label='Delete Conservative case']", visible: :visible

      right_edges = page.evaluate_script(<<~JS)
        (() => {
          const links = [...document.querySelectorAll("#{panel} li a, #{panel} li button")]
          return links.map((el) => el.getBoundingClientRect().right)
        })()
      JS
      assert right_edges.all? { |edge| edge <= 390 }, "all mobile row actions should fit in the viewport: #{right_edges.inspect}"
    end
  end

  private

  def resize_to(width, height)
    original = page.current_window.size
    page.current_window.resize_to(width, height)
    yield
  ensure
    page.current_window.resize_to(*original) if original
  end
end
