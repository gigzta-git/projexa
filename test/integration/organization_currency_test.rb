# frozen_string_literal: true

require "test_helper"

# The organization's currency, chosen by its admin (default AUD): every amount in
# the app formats in it, new projects start in it, and a project can still
# override it.
class OrganizationCurrencyTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
  end

  test "an organization starts in AUD" do
    assert_equal "AUD", @org.currency
    assert_equal "AUD", Organization.new(name: "New org").currency
  end

  test "an organization admin sets the currency in Company settings" do
    sign_in_as @admin

    get edit_admin_organization_settings_path
    assert_response :success
    assert_select "select[name='organization[currency]'] option[selected][value='AUD']"
    assert_select "select[name='organization[currency]'] option", minimum: 10

    patch admin_organization_settings_path, params: { organization: { currency: "NZD" } }

    assert_redirected_to edit_admin_organization_settings_path
    assert_equal "NZD", @org.reload.currency
  end

  test "a currency outside the list is refused" do
    sign_in_as @admin

    patch admin_organization_settings_path, params: { organization: { currency: "XYZ" } }

    assert_response :unprocessable_entity
    assert_equal "AUD", @org.reload.currency
  end

  test "a new project starts in the organization's currency" do
    @org.update!(currency: "GBP")
    sign_in_as @admin

    get new_project_path
    assert_response :success
    assert_select "select[name='project[currency]'] option[selected][value='GBP']"
  end

  test "a project can still override the organization's currency" do
    @org.update!(currency: "USD")
    project = @org.projects.create!(name: "Override job #{SecureRandom.hex(3)}", currency: "GBP")
    discipline = project.trade_disciplines.find_by!(code: "structure")
    trade = discipline.trades.create!(name: "Concrete", starts_on: Date.new(2027, 1, 1),
                                      finishes_on: Date.new(2027, 3, 31))
    trade.set_cost!(amount_cents: 1_000_000_00)
    sign_in_as @admin

    ensure_cash_flow(project)
    get overview_project_path(project)
    assert_response :success
    assert_select "[data-cash-flow-dashboard]", text: /\u00a31,000,000\.00/
  end

  test "a project created in the organization's currency shows it" do
    @org.update!(currency: "GBP")
    project = @org.projects.create!(name: "Org currency job #{SecureRandom.hex(3)}", currency: @org.currency)
    discipline = project.trade_disciplines.find_by!(code: "structure")
    trade = discipline.trades.create!(name: "Concrete", starts_on: Date.new(2027, 1, 1),
                                      finishes_on: Date.new(2027, 3, 31))
    trade.set_cost!(amount_cents: 500_000_00)
    sign_in_as @admin

    ensure_cash_flow(project)
    get overview_project_path(project)
    assert_response :success
    assert_select "[data-cash-flow-dashboard]", text: /\u00a3500,000\.00/
  end

  test "the money field shows the currency symbol and code" do
    @org.update!(currency: "NZD")
    project = @org.projects.create!(name: "Money field job #{SecureRandom.hex(3)}", currency: "NZD")
    sign_in_as @admin

    get new_project_trade_path(project)
    assert_response :success
    assert_select "label[for='trade_amount']", text: "Total"
    assert_select "input#trade_amount"
    assert_select "div.relative > span", text: "$"
    assert_select "div.relative > span", text: "NZD"
  end

  test "the money field follows a project's override" do
    @org.update!(currency: "USD")
    project = @org.projects.create!(name: "Override field job #{SecureRandom.hex(3)}", currency: "GBP")
    sign_in_as @admin

    get new_project_trade_path(project)
    assert_response :success
    assert_select "div.relative > span", text: "£"
    assert_select "div.relative > span", text: "GBP"
  end
end
