# frozen_string_literal: true

require "test_helper"

# Cash flows are user-specific: each member owns the ones they create, admins see
# every cash flow, and an owner (or an admin) can share a cash flow with other
# people who already have access to the project.
class CashFlowOwnershipSharingTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Owned flows #{SecureRandom.hex(3)}", currency: "AUD")
    @jarrad = @org.users.create!(username: "jarrad_owner", email: "jarrad_owner@example.com",
                                 password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :member)
    @other_member = @org.users.create!(username: "other_owner_member", email: "other_owner_member@example.com",
                                       password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :member)
    @client = @org.users.create!(username: "owner_client", email: "owner_client@example.com",
                                 password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    @jarrad.project_memberships.create!(project: @project)
    @other_member.project_memberships.create!(project: @project)
    @client.project_memberships.create!(project: @project)
  end

  test "a member with project access but no visible cash flow can create their own" do
    sign_in_as @jarrad

    get projects_path(open: @project.id)
    assert_response :success
    panel = css_select("#project-cash-flows-#{@project.id}").first
    assert_includes panel.text, "No cash flows yet."
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", new_project_cash_flow_path(@project),
                  text: "Create your first cash flow"

    get project_path(@project)
    assert_redirected_to new_project_cash_flow_path(@project)

    assert_difference -> { @project.cash_flows.count }, 1 do
      post project_cash_flows_path(@project), params: { cash_flow: { name: "Jarrad plan", forecast_stance: "balanced" } }
    end
    flow = @project.cash_flows.find_by!(name: "Jarrad plan")
    assert_equal @jarrad, flow.owner
    assert_redirected_to setup_project_cash_flow_path(@project, flow, step: "workbook")
  end

  test "a member can still create their own cash flow when an admin already has a private one" do
    sign_in_as @admin
    post project_cash_flows_path(@project), params: { cash_flow: { name: "Admin private", forecast_stance: "balanced" } }
    admin_flow = @project.cash_flows.find_by!(name: "Admin private")
    assert_equal @admin, admin_flow.owner

    sign_in_as @jarrad
    get projects_path(open: @project.id)
    assert_response :success
    panel = css_select("#project-cash-flows-#{@project.id}").first
    assert_includes panel.text, "No cash flows yet."
    assert_not_includes panel.text, "Admin private"
    get project_path(@project)
    assert_redirected_to new_project_cash_flow_path(@project)

    assert_difference -> { @project.cash_flows.count }, 1 do
      post project_cash_flows_path(@project), params: { cash_flow: { name: "Jarrad own", forecast_stance: "balanced" } }
    end
    jarrad_flow = @project.cash_flows.find_by!(name: "Jarrad own")
    assert_equal @jarrad, jarrad_flow.owner
    assert_not jarrad_flow.default?, "the admin's existing first flow stays the project default"

    sign_in_as @admin
    get projects_path(open: @project.id)
    assert_response :success
    panel = css_select("#project-cash-flows-#{@project.id}").first
    assert_includes panel.text, "Admin private"
    assert_includes panel.text, "Jarrad own"
  end

  test "admin sees every member's cash flow; other members only see what is shared" do
    sign_in_as @jarrad
    post project_cash_flows_path(@project), params: { cash_flow: { name: "Jarrad private", forecast_stance: "balanced" } }
    jarrad_flow = @project.cash_flows.find_by!(name: "Jarrad private")

    get project_cash_flow_path(@project, jarrad_flow)
    assert_response :success

    sign_in_as @admin
    get projects_path(open: @project.id)
    assert_response :success
    assert_includes css_select("#project-cash-flows-#{@project.id}").first.text, "Jarrad private"
    get project_cash_flow_path(@project, jarrad_flow)
    assert_response :success

    sign_in_as @other_member
    get projects_path(open: @project.id)
    assert_response :success
    assert_includes css_select("#project-cash-flows-#{@project.id}").first.text, "No cash flows yet."
    get project_cash_flow_path(@project, jarrad_flow)
    assert_response :not_found
  end

  test "an owner shares their cash flow with another member and a client; only owner or admin can manage sharing" do
    sign_in_as @jarrad
    post project_cash_flows_path(@project), params: { cash_flow: { name: "Jarrad shared", forecast_stance: "balanced" } }
    flow = @project.cash_flows.find_by!(name: "Jarrad shared")

    get share_project_cash_flow_path(@project, flow)
    assert_response :success
    assert_select "input[type=checkbox][name='user_ids[]'][value=?]", @other_member.id.to_s
    assert_select "input[type=checkbox][name='user_ids[]'][value=?]", @client.id.to_s
    assert_select "input[type=checkbox][name='user_ids[]'][value=?]", @jarrad.id.to_s, count: 0

    patch share_project_cash_flow_path(@project, flow),
          params: { user_ids: [ "", @other_member.id, @client.id ] }
    assert_redirected_to projects_path(open: @project.id)
    assert_equal [ @other_member.id, @client.id ].sort, flow.cash_flow_shares.pluck(:user_id).sort

    # The shared member sees it in their list and can open it.
    sign_in_as @other_member
    get projects_path(open: @project.id)
    assert_response :success
    assert_includes css_select("#project-cash-flows-#{@project.id}").first.text, "Jarrad shared"
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", share_project_cash_flow_path(@project, flow), count: 0
    get project_cash_flow_path(@project, flow)
    assert_response :success

    # A shared non-owner cannot change the sharing.
    get share_project_cash_flow_path(@project, flow)
    assert_redirected_to project_cash_flow_path(@project, flow)
    assert_match(/Only the cash flow's owner or an admin can share it/, flash[:alert])
    patch share_project_cash_flow_path(@project, flow), params: { user_ids: [ "" ] }
    assert_redirected_to project_cash_flow_path(@project, flow)
    assert_equal 2, flow.cash_flow_shares.count

    # The shared client can read it but cannot manage sharing.
    sign_in_as @client
    get projects_path(open: @project.id)
    assert_response :success
    assert_includes css_select("#project-cash-flows-#{@project.id}").first.text, "Jarrad shared"
    get project_cash_flow_path(@project, flow)
    assert_response :success
    get share_project_cash_flow_path(@project, flow)
    assert_response :redirect

    # An admin sees every flow and can manage sharing too.
    sign_in_as @admin
    get share_project_cash_flow_path(@project, flow)
    assert_response :success
    patch share_project_cash_flow_path(@project, flow), params: { user_ids: [ "", @other_member.id ] }
    assert_redirected_to projects_path(open: @project.id)
    assert_equal [ @other_member.id ], flow.cash_flow_shares.pluck(:user_id)
  end

  test "removing a person's project access removes their cash flow shares" do
    sign_in_as @jarrad
    post project_cash_flows_path(@project), params: { cash_flow: { name: "Jarrad removable", forecast_stance: "balanced" } }
    flow = @project.cash_flows.find_by!(name: "Jarrad removable")
    share = flow.cash_flow_shares.create!(user: @other_member)

    @other_member.project_memberships.find_by!(project: @project).destroy!

    assert_not CashFlowShare.exists?(share.id)
    sign_in_as @other_member
    get project_cash_flow_path(@project, flow)
    assert_response :not_found
  end
end
