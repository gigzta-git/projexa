# frozen_string_literal: true

require "test_helper"

# The project page's Delays and Cash by month sections share the card-head style
# and are collapsed by default.
class ProjectSectionsCollapseTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Collapse job #{SecureRandom.hex(3)}", currency: "AUD")
    trade = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Formwork", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 6, 30)
    )
    trade.set_cost!(amount_cents: 500_000_00)
  end

  test "both sections use the same card-head header and start collapsed" do
    sign_in_as @admin

    get cash_flow_view_path(@project)
    assert_response :success

    assert_select "section#delays summary.bg-card-head", count: 1
    assert_select "section#cash-by-month summary.bg-card-head", count: 1
    assert_select "section#delays summary h2", text: "Delays — days actually lost"
    assert_select "section#cash-by-month summary h2", text: "Cash by month — baseline and forecast"
    assert_select "section#delays details:not([open])", count: 1
    assert_select "section#cash-by-month details:not([open])", count: 1
    # The content is still in the page so it expands without another request.
    assert_select "section#delays form[action=?]", project_delays_path(@project), count: 1
    assert_select "section#cash-by-month table tbody tr", minimum: 1
  end

  test "an open query parameter expands the requested section only" do
    sign_in_as @admin

    get cash_flow_view_path(@project), params: { open: "cash-by-month", anchor: "cash-by-month" }
    assert_response :success
    assert_select "section#cash-by-month details[open]", count: 1
    assert_select "section#delays details:not([open])", count: 1

    get cash_flow_view_path(@project), params: { open: "delays", anchor: "delays" }
    assert_select "section#delays details[open]", count: 1
    assert_select "section#cash-by-month details:not([open])", count: 1
  end
end
