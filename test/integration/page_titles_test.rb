# frozen_string_literal: true

require "test_helper"

# Every screen names the product in the browser tab, not itself: the page heading
# already says where you are, and a long title is noise on a phone.
class PageTitlesTest < ActionDispatch::IntegrationTest
  test "every layout titles the tab Projexa" do
    get sign_in_path
    assert_select "title", text: "Projexa"

    sign_in_as users(:admin_user)

    get admin_dashboard_path
    assert_select "title", text: "Projexa"

    get admin_users_path
    assert_select "title", text: "Projexa"

    sign_in_as users(:verified_user)

    get edit_user_path
    assert_select "title", text: "Projexa"
  end
end
