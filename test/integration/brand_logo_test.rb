# frozen_string_literal: true

require "test_helper"

# The public sign-in/sign-up pages carry the Concept 1 DoshDeck mark and wordmark.
class BrandLogoTest < ActionDispatch::IntegrationTest
  test "sign in and sign up show the DoshDeck mark and split wordmark" do
    [ sign_in_path, sign_up_path ].each do |path|
      get path
      assert_response :success
      assert_select "svg[aria-label='DoshDeck mark']", minimum: 1
      assert_select "span", text: "Dosh"
      assert_select "span", text: "Deck"
      assert_no_match(/>P</, response.body)
    end
  end

  test "project and admin pages have a subtle Powered by DoshDeck footer" do
    sign_in_as users(:admin_user)

    get projects_path
    assert_response :success
    assert_select "footer", text: /Powered by/
    assert_select "footer svg[aria-label='DoshDeck mark']", count: 1

    get admin_dashboard_path
    assert_response :success
    assert_select "footer", text: /Powered by/
    assert_select "footer svg[aria-label='DoshDeck mark']", count: 1
  end

  test "the super admin header uses the DoshDeck mark when there is no organization" do
    sign_in_as users(:super_admin_user)
    get admin_dashboard_path
    assert_response :success
    assert_select "header svg[aria-label='DoshDeck mark']", minimum: 1
    assert_no_match(/org-brand-fallback/, response.body)
  end
end
