# frozen_string_literal: true

require "application_system_test_case"

# A member creates their own cash flow on a shared project and shares it with
# another member of the project from the Projects list.
class CashFlowSharingTest < ApplicationSystemTestCase
  setup do
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Share flow #{SecureRandom.hex(3)}", currency: "AUD")
    @owner = @org.users.create!(username: "flow_owner", email: "flow_owner@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :member)
    @colleague = @org.users.create!(username: "flow_colleague", email: "flow_colleague@example.com",
                                    password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :member)
    @owner.project_memberships.create!(project: @project)
    @colleague.project_memberships.create!(project: @project)
  end

  teardown do
    @project&.destroy
  end

  test "a member creates their own cash flow and shares it with a colleague" do
    sign_in_as @owner
    visit projects_path(open: @project.id)

    assert_selector "#project-cash-flows-#{@project.id}", visible: :visible
    assert_selector "#project-cash-flows-#{@project.id}", text: /No cash flows yet/

    within "#project-cash-flows-#{@project.id}" do
      click_link "Create your first cash flow"
    end
    fill_in "Name", with: "Owner plan"
    click_button "Create cash flow"
    assert_selector "h1", text: /Set up Owner plan/
    flow = @project.cash_flows.find_by!(name: "Owner plan")
    assert_equal @owner, flow.owner

    visit projects_path(open: @project.id)
    within "#project-cash-flows-#{@project.id}" do
      click_link "Share"
    end
    check "flow_colleague"
    click_button "Save sharing"

    assert_selector "#project-cash-flows-#{@project.id}", text: /Owner plan/
    assert_equal [ @colleague.id ], flow.cash_flow_shares.pluck(:user_id)

    find("button[title='Sign out']").click
    assert_current_path sign_in_path, wait: 10
    sign_in_as @colleague
    visit projects_path(open: @project.id)
    assert_selector "#project-cash-flows-#{@project.id}", text: /Owner plan/
    within "#project-cash-flows-#{@project.id}" do
      click_link "Open"
    end
    assert_current_path summary_project_cash_flow_path(@project, flow), ignore_query: true
    assert_selector "h1", text: "Summary"
    assert_selector "[data-project-header]", text: /Owner plan/
  end
end
