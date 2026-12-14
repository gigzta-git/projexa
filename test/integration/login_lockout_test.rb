# frozen_string_literal: true

require "test_helper"

# What a password guesser meets, and what a person with fat fingers meets.
class LoginLockoutTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:admin_user)
    @store = ActiveSupport::Cache::MemoryStore.new
  end

  def attempt(password: "wrong", username: @user.email)
    Rails.stub(:cache, @store) do
      post sign_in_url, params: { email: username, password: password }
    end
  end

  test "five wrong passwords are just mistakes" do
    5.times { attempt }

    Rails.stub(:cache, @store) do
      get sign_in_path
    end
    assert_response :success
    refute_match(/Too many attempts/, response.body)
  end

  test "the sixth is refused before the password is even checked" do
    6.times { attempt }

    # The right password is refused too: the account is locked, not the attempt.
    Rails.stub(:cache, @store) do
      post sign_in_url, params: { email: @user.email, password: "Secret1*3*5*" }
    end

    assert_redirected_to sign_in_path(email_hint: @user.email)
    assert_match(/Too many attempts for that account/, flash[:alert])
    assert_match(/minute/, flash[:alert])
  end

  test "signing in correctly after a few mistakes clears the count" do
    3.times { attempt }

    Rails.stub(:cache, @store) do
      post sign_in_url, params: { email: @user.email, password: "Secret1*3*5*" }
    end
    assert_redirected_to admin_dashboard_path

    Rails.stub(:cache, @store) do
      assert_equal 0, Projexa::LoginThrottle.failures(username: @user.email)
    end
  end

  test "a lock on one account does not touch another" do
    6.times { attempt }

    Rails.stub(:cache, @store) do
      post sign_in_url, params: { email: users(:verified_user).email, password: "Secret1*3*5*" }
    end

    refute_match(/Too many attempts/, flash[:alert].to_s)
  end

  test "an unknown username is locked the same way, so accounts cannot be discovered" do
    6.times { attempt(username: "nobody@example.com") }

    Rails.stub(:cache, @store) do
      post sign_in_url, params: { email: "nobody@example.com", password: "whatever" }
    end

    assert_match(/Too many attempts for that account/, flash[:alert])
  end
end
