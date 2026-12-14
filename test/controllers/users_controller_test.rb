# frozen_string_literal: true

require "test_helper"

class UsersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:verified_user)
    sign_in_as(@user)
  end

  test "should get edit" do
    get edit_user_url
    assert_response :success
    assert_select "h1", text: /My account/i
  end

  test "should get profile" do
    get profile_user_url
    assert_response :success
    assert_select "h1", text: @user.username
  end

  test "should update username" do
    patch user_url, params: {
      user: {
        username: "updated_lazza"
      }
    }

    assert_redirected_to edit_user_path
    assert_equal "updated_lazza", @user.reload.username
    assert_equal "Your account has been updated.", flash[:notice]
  end

  test "should fail update with invalid username" do
    patch user_url, params: {
      user: {
        username: "invalid user name with spaces and @#"
      }
    }

    assert_response :unprocessable_entity
  end

  test "should redirect to profile if redirect_to contains profile" do
    patch user_url, params: {
      redirect_to: profile_user_path,
      user: {
        username: "profile_updated"
      }
    }

    assert_redirected_to profile_user_path
    assert_equal "profile_updated", @user.reload.username
  end

  test "unauthenticated user cannot access edit" do
    delete session_url(@user.sessions.last)
    get edit_user_url
    assert_redirected_to sign_in_url
  end

  test "ignores an absolute redirect_to and falls back to the account page" do
    patch user_url, params: {
      redirect_to: "https://evil.example.com/steal",
      user: { username: "safe_redirect" }
    }

    assert_redirected_to edit_user_path
  end

  test "ignores a protocol-relative redirect_to" do
    patch user_url, params: {
      redirect_to: "//evil.example.com/steal",
      user: { username: "safe_redirect_2" }
    }

    assert_redirected_to edit_user_path
  end
end
