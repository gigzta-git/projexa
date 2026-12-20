# frozen_string_literal: true

require "test_helper"

# Sharing a project with a member: the admin ticks projects on the member's page;
# the member then works inside Projects and Trade Structure only, and nowhere else
# in the admin area.
class AdminMemberProjectAccessTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @member = users(:verified_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Shared job #{SecureRandom.hex(3)}", currency: "AUD")
    @other = @org.projects.create!(name: "Other job #{SecureRandom.hex(3)}", currency: "AUD")
  end

  def share(project)
    @member.project_memberships.create!(project: project)
  end

  # --- the admin's side ------------------------------------------------------

  test "an admin ticks a project for a member on the member's user page" do
    sign_in_as @admin

    get admin_user_path(@member)
    assert_response :success
    assert_select "h2", text: /Project access/
    assert_select "input[type=checkbox][name='project_ids[]'][value=?]", @project.id.to_s
    assert_select "input[type=submit][value='Save access']"

    patch project_access_admin_user_path(@member), params: { project_ids: [ @project.id, "" ] }

    assert_redirected_to admin_user_path(@member)
    assert_equal [ @project.id ], @member.project_memberships.pluck(:project_id)

    follow_redirect!
    assert_select "input[type=checkbox][name='project_ids[]'][value=?][checked]", @project.id.to_s
    assert_select "input[type=checkbox][name='project_ids[]'][value=?]", @other.id.to_s
    assert_select "input[type=checkbox][name='project_ids[]'][value=?][checked]", @other.id.to_s, count: 0
  end

  test "saving an empty list takes every project away again" do
    share(@project)
    @member.update_columns(last_project_id: @project.id)
    sign_in_as @admin

    patch project_access_admin_user_path(@member), params: { project_ids: [ "" ] }

    assert_equal 0, @member.project_memberships.count
    assert_nil @member.reload.last_project_id, "a project taken away cannot stay their landing"
  end

  test "only the organization's own projects can be shared" do
    foreign = organizations(:globex).projects.create!(name: "Globex job")
    sign_in_as @admin

    patch project_access_admin_user_path(@member), params: { project_ids: [ foreign.id ] }

    assert_equal 0, @member.project_memberships.count
    assert_equal 0, foreign.project_memberships.count
  end

  test "an admin is refused project access — they can open every project already" do
    colleague = @org.users.create!(username: "colleague", email: "colleague@example.com",
                                   password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :admin)
    sign_in_as @admin

    patch project_access_admin_user_path(colleague), params: { project_ids: [ @project.id ] }

    assert_redirected_to admin_user_path(colleague)
    assert_equal 0, colleague.project_memberships.count
  end

  test "a member cannot change anybody's project access" do
    sign_in_as @member

    patch project_access_admin_user_path(@member), params: { project_ids: [ @project.id ] }

    assert_redirected_to root_path
    assert_equal 0, @member.project_memberships.count
  end

  # --- assigning from the edit form and the list -----------------------------

  test "an admin assigns projects on the member's edit form" do
    sign_in_as @admin

    get edit_admin_user_path(@member)
    assert_response :success
    assert_select "input[type=checkbox][name='user[project_ids][]'][value=?]", @project.id.to_s

    patch admin_user_path(@member), params: {
      user: { username: @member.username, email: @member.email, role: "member",
              project_ids: [ @project.id, "" ] }
    }

    assert_redirected_to admin_user_path(@member)
    assert_equal [ @project.id ], @member.project_memberships.pluck(:project_id)
  end

  test "unticking a project in the edit form takes it away" do
    share(@project)
    share(@other)
    sign_in_as @admin

    patch admin_user_path(@member), params: {
      user: { username: @member.username, role: "member", project_ids: [ @project.id, "" ] }
    }

    assert_equal [ @project.id ], @member.project_memberships.pluck(:project_id)
  end

  test "an update that does not carry the project field leaves access alone" do
    share(@project)
    sign_in_as @admin

    patch admin_user_path(@member), params: { user: { username: "renamed_member" } }

    assert_equal "renamed_member", @member.reload.username
    assert_equal [ @project.id ], @member.project_memberships.pluck(:project_id)
  end

  test "creating a member with a project ticked shares it straight away" do
    sign_in_as @admin

    post admin_users_path, params: { user: {
      username: "newbie_member", email: "newbie@example.com", role: "member",
      password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*",
      project_ids: [ @project.id, "" ]
    } }

    created = @org.users.find_by!(username: "newbie_member")
    assert_equal [ @project.id ], created.project_memberships.pluck(:project_id)
  end

  test "an admin's edit form says every project is open and offers no ticks" do
    sign_in_as @admin

    get edit_admin_user_path(@admin)

    assert_response :success
    assert_select "p", text: /An admin can open every project in the organization/
    assert_select "input[type=checkbox][name='user[project_ids][]']", count: 0
  end

  test "the users list shows how many projects a member can open" do
    share(@project)
    sign_in_as @admin

    get admin_users_path

    assert_response :success
    assert_select "th", text: "Projects"
    assert_select "td", text: "1 project"
    assert_select "td", text: "All projects"
  end

  # --- the member's side -----------------------------------------------------

  test "a member opens the shared project, its trade structure and edits it" do
    share(@project)
    second = @org.projects.create!(name: "Second shared #{SecureRandom.hex(3)}", currency: "AUD")
    share(second)
    sign_in_as @member

    get projects_path
    assert_response :success
    assert_select ".project-name", text: @project.name
    assert_select ".project-name", text: second.name
    assert_select "a[href=?]", project_path(@project), count: 0
    assert_select "a[href=?]", project_path(second), count: 0
    assert_select "a[href=?]", project_path(@other), count: 0

    get project_path(@project)
    assert_redirected_to new_project_cash_flow_path(@project)
    follow_redirect!
    assert_response :success
    assert_select "h1", text: "Create your first cash flow"

    get project_trade_disciplines_path(@project)
    assert_response :success
    assert_select "h1", text: /Trade disciplines/

    discipline = @project.trade_disciplines.find_by!(code: "fit-out")
    post project_trades_path(@project), params: {
      trade: { trade_discipline_id: discipline.id, name: "Member's trade",
               starts_on: "2027-01-04", finishes_on: "2027-03-31",
               amount: "10,000", spread: "even" }
    }
    assert_redirected_to project_path(@project)
    assert_equal 1, @project.trades.where(name: "Member's trade").count

    post project_delays_path(@project), params: {
      project_delay: { kind: "weather", label: "Rain", starts_on: "2027-02-01",
                       finishes_on: "2027-02-05", days_lost: 3, scope: "project", method: "stretch" }
    }
    assert_equal 1, @project.delays.count
  end

  test "a member cannot open or change project settings" do
    share(@project)
    sign_in_as @member

    get project_path(@project)
    follow_redirect!
    assert_response :success
    assert_select "a[href=?]", edit_project_path(@project), count: 0

    ensure_cash_flow(@project).update!(owner: @member)
    get cash_flow_view_path(@project)
    assert_response :success
    assert_select "a[href=?]", edit_project_cash_flow_path(@project, @project.default_cash_flow),
                  text: /Change the stance/

    get edit_project_path(@project)
    assert_redirected_to project_cash_flow_path(@project, @project.default_cash_flow)
    assert_match(/Only an organization admin can change project settings/, flash[:alert])

    patch project_path(@project), params: { project: { name: "Member renamed" } }
    assert_redirected_to project_cash_flow_path(@project, @project.default_cash_flow)
    assert_not_equal "Member renamed", @project.reload.name
    assert_equal "balanced", @project.default_cash_flow.forecast_stance
  end

  test "a member with access can open the import report; one without cannot" do
    share(@project)
    sign_in_as @member

    get project_imports_path(@project)
    assert_response :success
    assert_select "h1", text: "Import report"

    get project_imports_path(@other)
    assert_response :not_found
  end

  test "a project that is not shared with the member is not found" do
    share(@project)
    foreign = organizations(:globex).projects.create!(name: "Globex job")
    sign_in_as @member

    get project_path(@other)
    assert_response :not_found

    get project_trade_disciplines_path(@other)
    assert_response :not_found

    get project_path(foreign)
    assert_response :not_found
  end

  test "the member's top bar shows Projects only; Trade disciplines is on the project page" do
    share(@project)
    sign_in_as @member

    get project_path(@project)
    follow_redirect!

    assert_response :success
    nav = css_select("nav a")
    assert_includes nav.map { |link| link.text.strip }, "Projects"
    assert_not_includes nav.map { |link| link.text.strip }, "Trade disciplines"
    %w[Dashboard Users Activity Settings].each do |label|
      assert_not_includes nav.map { |link| link.text.strip }, label,
                          "a member with project access should not see #{label} in the bar"
    end
    assert_select "nav a[href=?]", project_trade_disciplines_path(@project), count: 0

    ensure_cash_flow(@project).update!(owner: @member)
    get cash_flow_view_path(@project)
    assert_select "main a[href=?]", project_trade_disciplines_path(@project), text: "Trade disciplines", minimum: 1
  end

  test "the admin screens stay shut for a member with project access" do
    share(@project)
    sign_in_as @member

    [ admin_dashboard_path, admin_users_path, admin_activity_index_path, edit_admin_organization_settings_path ].each do |path|
      get path
      assert_redirected_to root_path, "#{path} must stay admin-only"
    end
  end

  test "a member with access cannot create a new project" do
    share(@project)
    share(@org.projects.create!(name: "Second shared #{SecureRandom.hex(3)}", currency: "AUD"))
    sign_in_as @member

    get projects_path
    assert_response :success
    assert_select "a", text: "New project", count: 0

    get new_project_path
    assert_redirected_to projects_path

    post projects_path, params: { project: { name: "Member's own", currency: "AUD", working_days: %w[1 2 3 4 5] } }
    assert_redirected_to projects_path
    assert_equal 0, @org.projects.where(name: "Member's own").count
  end

  # --- landing ---------------------------------------------------------------

  test "a member with access signs in to the last project they worked in" do
    share(@project)
    @member.update_columns(last_project_id: @project.id)

    post sign_in_path, params: { email: @member.email, password: "Secret1*3*5*" }

    assert_redirected_to project_path(@project)
  end

  test "a member with one shared project and no remembered project signs in to the projects list" do
    share(@project)

    post sign_in_path, params: { email: @member.email, password: "Secret1*3*5*" }

    assert_redirected_to projects_path
  end

  test "a member with several shared projects and no remembered project signs in to the projects list" do
    share(@project)
    share(@other)

    post sign_in_path, params: { email: @member.email, password: "Secret1*3*5*" }

    assert_redirected_to projects_path
  end

  test "a last project that is no longer shared falls back to the projects list" do
    share(@project)
    share(@other)
    third = @org.projects.create!(name: "No longer shared #{SecureRandom.hex(3)}", currency: "AUD")
    @member.update_columns(last_project_id: third.id)

    post sign_in_path, params: { email: @member.email, password: "Secret1*3*5*" }

    assert_redirected_to projects_path
  end

  test "root takes a member with one shared project to the projects list" do
    share(@project)
    sign_in_as @member

    get root_path

    assert_redirected_to projects_path
  end

  test "root sends a member with several shared projects to the projects list" do
    share(@project)
    share(@other)
    sign_in_as @member

    get root_path

    assert_redirected_to projects_path
  end
end
