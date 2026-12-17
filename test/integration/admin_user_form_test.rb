# frozen_string_literal: true

require "test_helper"

# The admin user form edits someone else's account. Password managers see a
# username field next to password fields, decide it's a login, and fill the
# administrator's own saved account into it — which looked like "Fork1's username
# is trimadmin". The form opts out.
class AdminUserFormTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @target = users(:verified_user)
    sign_in_as @admin
  end

  test "editing a user does not invite a password manager to fill it" do
    get edit_admin_user_path(@target)

    assert_response :success
    # The real value, from the database.
    assert_select "input[name='user[username]'][value=?]", @target.username
    # And the opt-out hints, so nothing overwrites it in the browser.
    assert_select "input[name='user[username]'][autocomplete='off']"
    assert_select "input[name='user[username]'][data-1p-ignore='true']"
    assert_select "input[name='user[username]'][data-lpignore='true']"
    # No password inputs on the edit form: passwords are set on the user's page, so a
    # password manager has no password field here to mistake the form for a login.
    assert_select "input[name='user[password]']", count: 0
    assert_select "input[name='user[password_confirmation]']", count: 0
    assert_select "a[href=?]", admin_user_path(@target), text: /Set password on their page/
  end

  test "the new user form keeps its password fields opted out of password managers" do
    get new_admin_user_path

    assert_response :success
    assert_select "input[name='user[password]'][autocomplete='new-password']"
    assert_select "input[name='user[password]'][data-1p-ignore='true']"
    assert_select "input[name='user[username]'][data-lpignore='true']"
  end

  test "the sign-in form keeps its normal autocomplete" do
    reset!
    get sign_in_path

    assert_response :success
    # People signing in *should* be able to autofill; this form is not opted out.
    assert_select "input[name='email']", count: 1
    assert_select "input[name='email'][data-1p-ignore]", count: 0
  end
end
