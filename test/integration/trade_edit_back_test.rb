# frozen_string_literal: true

require "test_helper"

class TradeEditBackTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:admin_user)
    name = "Back test #{SecureRandom.hex(3)}"
    post projects_path, params: { project: { name: name, currency: "AUD", working_days: %w[1 2 3 4 5] } }
    @project = Project.find_by!(name: name)
    @discipline = @project.trade_disciplines.find_by!(code: "structure")
    post project_trades_path(@project), params: {
      trade: { trade_discipline_id: @discipline.id, name: "Formwork", starts_on: "2027-01-04",
               finishes_on: "2027-06-30", amount: "600,000", spread: "monthly" }
    }
    @trade = @project.trades.find_by!(name: "Formwork")
  end

  test "the trade edit page back button returns to Trade disciplines when opened from a trade link" do
    return_to = project_trade_disciplines_path(@project, open_trade: @trade.id)

    get project_trade_path(@project, @trade, return_to: return_to)
    assert_response :success
    assert_select "a[href=?]", edit_project_trade_path(@project, @trade, return_to: return_to), text: "Edit trade"

    get edit_project_trade_path(@project, @trade, return_to: return_to)
    assert_response :success
    assert_select "a[aria-label='Back'][href=?]", return_to

    get edit_project_trade_path(@project, @trade)
    assert_select "a[aria-label='Back'][href=?]", project_trade_disciplines_path(@project, open_trade: @trade.id)
  end
end
