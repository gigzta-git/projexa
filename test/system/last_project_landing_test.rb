# frozen_string_literal: true

require "application_system_test_case"

# The way back in: whoever has been working in a project lands on it again.
class LastProjectLandingTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Landing Project", client_name: "Binah", currency: "AUD")
  end

  teardown do
    @project&.destroy
  end

  test "signing in comes back to the project you were last working in" do
    sign_in_as(@admin)
    visit admin_project_path(@project)
    assert_selector "h1", text: "Landing Project"

    find("button[title='Sign out']").click
    assert_current_path sign_in_path, wait: 10

    fill_in "Email or username", with: @admin.username
    fill_in "Password", with: "Secret1*3*5*"
    click_button "Sign in"

    assert_current_path admin_project_path(@project), ignore_query: true
    assert_selector "h1", text: "Landing Project"
  end

  test "hitting the root after working in a project opens that project" do
    sign_in_as(@admin)
    visit admin_project_path(@project)
    assert_selector "h1", text: "Landing Project"

    visit root_path

    assert_current_path admin_project_path(@project), ignore_query: true
    assert_selector "h1", text: "Landing Project"
  end
end
