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
    assert_includes panel.text, "No cash flows shared with you yet."
    assert_not_includes panel.text, "Admin private"
    get project_path(@project)
    assert_redirected_to new_project_cash_flow_path(@project)

    assert_difference -> { @project.cash_flows.count }, 1 do
      post project_cash_flows_path(@project), params: { cash_flow: { name: "Jarrad own", forecast_stance: "balanced" } }
    end
    jarrad_flow = @project.cash_flows.find_by!(name: "Jarrad own")
    assert_equal @jarrad, jarrad_flow.owner
    assert jarrad_flow.default?, "each owner's first flow is their own default"
    assert admin_flow.reload.default?, "the admin's flow stays the admin's default"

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
    assert_includes css_select("#project-cash-flows-#{@project.id}").first.text, "No cash flows shared with you yet."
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

    # The owner sees full management actions on their own row.
    get projects_path(open: @project.id)
    assert_response :success
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", share_project_cash_flow_path(@project, flow),
                  text: "Share"
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", edit_project_cash_flow_path(@project, flow),
                  text: "Edit"

    # The shared member sees it in their list, can open it, but gets no management actions.
    sign_in_as @other_member
    get projects_path(open: @project.id)
    assert_response :success
    assert_includes css_select("#project-cash-flows-#{@project.id}").first.text, "Jarrad shared"
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", share_project_cash_flow_path(@project, flow), count: 0
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", edit_project_cash_flow_path(@project, flow), count: 0
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", confirm_destroy_project_cash_flow_path(@project, flow), count: 0
    assert_select "#project-cash-flows-#{@project.id} form[action=?]", make_default_project_cash_flow_path(@project, flow), count: 0
    get project_cash_flow_path(@project, flow)
    assert_response :success

    # A shared non-owner cannot change the sharing or manage the cash flow itself.
    get share_project_cash_flow_path(@project, flow)
    assert_redirected_to project_cash_flow_path(@project, flow)
    assert_match(/Only the cash flow's owner or an admin can share it/, flash[:alert])
    patch share_project_cash_flow_path(@project, flow), params: { user_ids: [ "" ] }
    assert_redirected_to project_cash_flow_path(@project, flow)
    assert_equal 2, flow.cash_flow_shares.count

    get edit_project_cash_flow_path(@project, flow)
    assert_redirected_to project_cash_flow_path(@project, flow)
    assert_match(/Only the cash flow's owner or an admin can change it/, flash[:alert])

    patch project_cash_flow_path(@project, flow), params: { cash_flow: { name: "Hijacked" } }
    assert_redirected_to project_cash_flow_path(@project, flow)
    assert_equal "Jarrad shared", flow.reload.name

    get confirm_destroy_project_cash_flow_path(@project, flow)
    assert_redirected_to project_cash_flow_path(@project, flow)

    assert_no_difference -> { CashFlow.count } do
      delete project_cash_flow_path(@project, flow), params: { confirmation: flow.name }
    end
    assert_redirected_to project_cash_flow_path(@project, flow)

    patch make_default_project_cash_flow_path(@project, flow)
    assert_redirected_to project_cash_flow_path(@project, flow)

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

  test "the projects list projects each person's own default flow, not a hidden one" do
    admin_flow = @project.cash_flows.create!(name: "Admin private", forecast_stance: "aggressive", owner: @admin)
    admin_trade = admin_flow.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Formwork", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 26)
    )
    admin_trade.set_cost!(amount_cents: 300_000_00)

    member_flow = @project.cash_flows.create!(name: "Member conservative", forecast_stance: "conservative",
                                              owner: @jarrad)
    member_trade = member_flow.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Formwork", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 26)
    )
    member_trade.set_cost!(amount_cents: 300_000_00)
    assert admin_flow.reload.default?
    assert member_flow.default?

    sign_in_as @jarrad
    get projects_path
    assert_response :success
    assert_match(/\$315,000\.00/, response.body, "the member sees their own flow's allowance")
    assert_no_match(/Admin private/, response.body)
    assert_select "#project-cash-flows-#{@project.id}", text: /Member conservative/
    assert_select "#project-cash-flows-#{@project.id}", text: /Admin private/, count: 0
  end

  test "legacy project summary and PDF routes do not expose a hidden admin cash flow" do
    sign_in_as @admin
    admin_flow = @project.cash_flows.create!(name: "Admin private", forecast_stance: "aggressive", owner: @admin)
    @project.cash_flows.create!(name: "Admin second", forecast_stance: "aggressive", owner: @admin)
    assert_equal admin_flow, @project.default_cash_flow

    sign_in_as @other_member
    get summary_project_path(@project)
    assert_response :success
    assert_not_includes response.body, "Admin private"
    assert_not_includes response.body, "Admin second"

    get cash_flow_project_path(@project, format: :pdf)
    assert_response :success
    pdf = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join("\n")
    assert_not_includes pdf, "Admin private"
    assert_not_includes pdf, "Admin second"
  end

  test "sharing a cash flow grants access directly without project membership" do
    sign_in_as @jarrad
    post project_cash_flows_path(@project), params: { cash_flow: { name: "Jarrad removable", forecast_stance: "balanced" } }
    flow = @project.cash_flows.find_by!(name: "Jarrad removable")
    share = flow.cash_flow_shares.create!(user: @other_member)

    @other_member.project_memberships.find_by!(project: @project).destroy!

    assert CashFlowShare.exists?(share.id)
    sign_in_as @other_member
    get project_cash_flow_path(@project, flow)
    assert_response :success
  end
  test "a shared user can duplicate a cash flow and edit their own copy independently" do
    sign_in_as @admin
    source = @project.cash_flows.create!(name: "Admin plan", forecast_stance: "balanced", owner: @admin)
    trade = source.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Formwork", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 26)
    )
    trade.set_cost!(amount_cents: 300_000_00)
    source.cash_flow_shares.create!(user: @other_member)

    sign_in_as @other_member
    get project_cash_flow_path(@project, source)
    assert_response :success
    assert_select "form[action=?] button[aria-label='Duplicate cash flow']",
                  duplicate_project_cash_flow_path(@project, source)

    get projects_path(open: @project.id)
    assert_response :success
    assert_select "#project-cash-flows-#{@project.id} form[action=?] button",
                  duplicate_project_cash_flow_path(@project, source)

    assert_difference -> { @project.cash_flows.count }, 1 do
      post duplicate_project_cash_flow_path(@project, source)
    end
    copy = @project.cash_flows.order(:id).last
    assert_equal @other_member, copy.owner
    assert_equal "Admin plan (copy)", copy.name
    assert_redirected_to summary_project_cash_flow_path(@project, copy)
    assert_match(/this copy is yours to edit/, flash[:notice])

    copied_trade = copy.trade_disciplines.find_by!(code: "structure").trades.find_by!(name: "Formwork")
    assert_equal 300_000_00, copied_trade.total_cents
    copied_trade.update!(name: "Formwork revised")
    assert_equal "Formwork", trade.reload.name, "editing the copy does not change the shared source"
    assert_equal @admin, source.reload.owner
  end

  test "a client cannot duplicate a cash flow" do
    source = @project.cash_flows.create!(name: "Shared to client", forecast_stance: "balanced", owner: @admin)
    source.cash_flow_shares.create!(user: @client)
    sign_in_as @client

    assert_no_difference -> { @project.cash_flows.count } do
      post duplicate_project_cash_flow_path(@project, source)
    end
    assert_redirected_to project_path(@project)
  end
  test "the projects list and cash flow pages clearly show when a cash flow is shared" do
    flow = @project.cash_flows.create!(name: "Collaborative plan", forecast_stance: "balanced", owner: @jarrad)
    flow.cash_flow_shares.create!(user: @other_member)

    sign_in_as @jarrad
    get projects_path(open: @project.id)
    assert_response :success
    assert_select "#project-cash-flows-#{@project.id} span[title='Shared with other_owner_member']"

    sign_in_as @other_member
    get projects_path(open: @project.id)
    assert_response :success
    assert_select "#project-cash-flows-#{@project.id}", text: /Shared with you/

    get project_cash_flow_path(@project, flow)
    assert_response :success
    assert_select "span", text: /Shared with you/

    get summary_project_cash_flow_path(@project, flow)
    assert_response :success
    assert_select "span", text: /Shared with you/
  end
  test "an admin sees their own and each user's cash flows grouped in collapsible sections" do
    admin_flow = @project.cash_flows.create!(name: "Admin plan", forecast_stance: "balanced", owner: @admin)
    member_flow = @project.cash_flows.create!(name: "Member plan", forecast_stance: "conservative", owner: @jarrad)
    sign_in_as @admin

    get projects_path(open: @project.id)
    assert_response :success
    assert_select "#project-cash-flows-#{@project.id} details[open] summary", text: /Your cash flows/
    assert_select "#project-cash-flows-#{@project.id} details[open] summary", text: /jarrad_owner's cash flows/
    assert_select "#project-cash-flows-#{@project.id} a", text: "Admin plan"
    assert_select "#project-cash-flows-#{@project.id} a", text: "Member plan"
    assert_select "#project-cash-flows-#{@project.id} details summary", count: 2
  end
  test "the shared badge scales to many recipients with avatars and an overflow count" do
    flow = @project.cash_flows.create!(name: "Team plan", forecast_stance: "balanced", owner: @jarrad)
    users = 4.times.map do |index|
      @org.users.create!(username: "shared_user_#{index}_#{SecureRandom.hex(2)}",
                         email: "shared_user_#{index}_#{SecureRandom.hex(2)}@example.com",
                         password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :member)
    end
    users.each { |user| flow.cash_flow_shares.create!(user: user) }

    sign_in_as @jarrad
    get projects_path(open: @project.id)
    assert_response :success
    badge = css_select("#project-cash-flows-#{@project.id} span[aria-label^='Shared with']").first
    assert badge
    assert_includes badge.text, "Shared"
    assert_includes badge.text, "+1"
    assert_includes badge["title"], users.first.username
  end
  test "invited accounts are not active project members and cannot be shared a cash flow" do
    invited = @org.users.create!(username: "invited_share_#{SecureRandom.hex(3)}",
                                 email: "invited_share_#{SecureRandom.hex(3)}@example.com",
                                 role: :member, invited_at: Time.current)
    refute invited.active?
    assert_not_includes @project.active_team_members.to_a, invited
    membership = @project.project_memberships.new(user: invited)
    refute membership.valid?
    assert_includes membership.errors[:user].join, "active account"

    assert_difference -> { CashFlow.count }, 1 do
      sign_in_as @admin
      post project_cash_flows_path(@project), params: { cash_flow: { name: "Active team flow", forecast_stance: "balanced" } }
    end
    flow = @project.cash_flows.find_by!(name: "Active team flow")
    get share_project_cash_flow_path(@project, flow)
    assert_response :success
    assert_select "input[type=checkbox][name='user_ids[]'][value=?]", invited.id.to_s, count: 0
    assert_select "input[type=checkbox][name='user_ids[]'][value=?]", @other_member.id.to_s

    share = flow.cash_flow_shares.new(user: invited)
    refute share.valid?
    assert_includes share.errors[:user].join, "active account"
  end
end
