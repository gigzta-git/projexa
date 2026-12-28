# frozen_string_literal: true

require "test_helper"

class ProjectRemovalTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    sign_in_as @admin
    @project = @org.projects.create!(name: "Remove me #{SecureRandom.hex(3)}", currency: "AUD")
  end

  test "an admin removes a project by typing its name on the confirmation page" do
    get edit_project_path(@project)
    assert_response :success
    assert_select "a[href=?]", confirm_destroy_project_path(@project), text: "Remove project"

    get projects_path
    assert_response :success
    assert_select "#project-cash-flows-#{@project.id} a[href=?]",
                  confirm_destroy_project_path(@project), text: "Remove project"

    get confirm_destroy_project_path(@project)
    assert_response :success
    assert_select "h1", text: "Remove project"
    assert_select "code", text: @project.name
    assert_select "form[data-controller~='import-progress'][data-controller~='confirm-name'] [role='progressbar']"
    assert_select "input[data-confirm-name-target='input']"
    assert_select "input[type='submit'][data-confirm-name-target='submit'][data-import-progress-target='submit']"

    assert_no_difference -> { Project.count } do
      delete project_path(@project)
    end
    assert_response :unprocessable_entity
    assert_match(/Type &quot;.*&quot; exactly to confirm — nothing was deleted/, response.body)
    assert Project.exists?(@project.id)

    assert_no_difference -> { Project.count } do
      delete project_path(@project), params: { confirmation: "wrong" }
    end
    assert_response :unprocessable_entity

    assert_difference -> { Project.count }, -1 do
      delete project_path(@project), params: { confirmation: @project.name }
    end
    assert_redirected_to projects_path
    assert_match(/Project '.*' deleted/, flash[:notice])
  end

  test "a project with cash flows cannot be removed" do
    @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", owner: @admin)

    get edit_project_path(@project)
    assert_response :success
    assert_select "a", text: "Remove project", count: 0
    assert_select "p", text: /project has cash flows/i

    get projects_path
    assert_response :success
    assert_select "#project-cash-flows-#{@project.id} a", text: "Remove project", count: 0

    get confirm_destroy_project_path(@project)
    assert_redirected_to edit_project_path(@project)
    assert_match(/remove all of its cash flows/i, flash[:alert])

    assert_no_difference -> { Project.count } do
      delete project_path(@project), params: { confirmation: @project.name }
    end
    assert_redirected_to edit_project_path(@project)
    assert_match(/remove all of its cash flows/i, flash[:alert])
  end

  test "a member cannot remove a project" do
    member = @org.users.create!(username: "remove_member_#{SecureRandom.hex(3)}",
                                email: "remove_member_#{SecureRandom.hex(3)}@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :member)
    member.project_memberships.create!(project: @project)
    sign_in_as member

    get confirm_destroy_project_path(@project)
    assert_redirected_to projects_path
    assert_match(/Only an organization admin can remove projects/, flash[:alert])

    assert_no_difference -> { Project.count } do
      delete project_path(@project), params: { confirmation: @project.name }
    end
    assert_redirected_to projects_path
    assert_match(/Only an organization admin can remove projects/, flash[:alert])
  end
end
