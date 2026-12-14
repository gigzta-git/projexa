# frozen_string_literal: true

require "test_helper"

# Index pages must not render unbounded history. These tests push past one page
# (Pagy's limit is 15) and assert both that the list is bounded and that the
# second page is reachable.
class PaginationTest < ActionDispatch::IntegrationTest
  LIMIT = Pagy.options[:limit]

  setup do
    @org = organizations(:acme)
    @admin = users(:admin_user)
  end

  test "the admin users list is paginated" do
    # Fixtures already contribute several users; add enough to exceed a page.
    LIMIT.times do |i|
      User.create!(username: "bulk_user_#{i}", email: "bulk#{i}@example.com",
                   password: "Secret1*3*5*", role: "member", organization: @org)
    end
    sign_in_as @admin

    get admin_users_url
    assert_response :success
    assert_select "nav[aria-label='Pagination']"
    assert_select "a[href*='page=2']"
  end

  test "the second page is served" do
    (LIMIT + 3).times do |i|
      User.create!(username: "second_page_#{i}", email: "page#{i}@example.com",
                   password: "Secret1*3*5*", role: "member", organization: @org)
    end
    sign_in_as @admin

    get admin_users_url(page: 2)
    assert_response :success
    assert_select "nav[aria-label='Pagination']"
    assert_match(/Page 2 of 2/, response.body)
  end

  test "a single short list shows no pager" do
    sign_in_as @admin

    get admin_users_url
    assert_response :success
    assert_select "nav[aria-label='Pagination']", count: 0
  end
end
