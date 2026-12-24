# frozen_string_literal: true

require "test_helper"

# Flash messages have to actually reach the page. `notice` used to be skipped by
# both layouts, so "Settings updated", "Invitation sent" and "Welcome to Projexa"
# were set and never seen.
class FlashMessagesTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup { ActionMailer::Base.deliveries.clear }

  test "an admin sees a settings notice" do
    sign_in_as users(:admin_user)

    patch admin_organization_settings_path, params: { organization: { time_zone: "Sydney" } }

    follow_redirect!
    assert_select "#flash-messages" do
      assert_select "*", text: /Settings updated/
    end
  end

  test "an admin sees the invitation notice" do
    sign_in_as users(:admin_user)

    perform_enqueued_jobs do
      post admin_invitations_path, params: { user: { email: "newperson@example.com", role: "member" } }
    end

    follow_redirect!
    assert_select "#flash-messages" do
      assert_select "*", text: /Invitation sent to newperson@example.com/
    end
  end

  # Signing in lands straight on the person's own section, so the toast survives.
  test "a signing-in user is told it worked" do
    member = users(:verified_user)
    post sign_in_path, params: { email: member.email, password: "Secret1*3*5*" }

    assert_redirected_to edit_user_path
    follow_redirect!
    assert_select "#flash-messages" do
      assert_select "*", text: /Signed in successfully/
    end
  end

  test "a super admin signing in must complete two-factor setup before reaching the dashboard" do
    super_admin = users(:super_admin_user)
    post sign_in_path, params: { email: super_admin.email, password: "Secret1*3*5*" }
    assert_redirected_to two_factor_path

    complete_two_factor!(super_admin)
    follow_redirect!
    assert_response :success
    assert_select "h1", text: "Save your recovery codes"
  end

  # A failed sign-in is announced once, on the form itself. It used to be the toast
  # alone, which needs JavaScript and vanishes after a few seconds — so a mistyped
  # password looked like a button that did nothing.
  test "a failed sign-in is reported once, on the form" do
    post sign_in_path, params: { email: users(:admin_user).email, password: "wrong-password" }

    follow_redirect!
    assert_response :success
    assert_equal 1, response.body.scan("Email or password is incorrect").size
    assert_select "div.bg-danger\\/10", count: 1
    assert_select "#flash-messages [data-flash-type='error']", count: 0
  end

  # `alert` keeps its error tone in the app layouts — a white card with a red edge and ink text,
  # not the solid red slab it used to be.
  test "alerts still render as errors" do
    sign_in_as users(:admin_user)

    post admin_invitations_path, params: { user: { email: users(:verified_user).email } } # already a member
    follow_redirect!
    assert_select "#flash-messages [data-flash-type='error']"
  end

  test "a success renders in the brand tone, not the error one" do
    sign_in_as users(:admin_user)
    follow_redirect!

    assert_select "#flash-messages [data-flash-type='success']", count: 1
  end
end
