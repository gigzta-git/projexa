# frozen_string_literal: true

require "test_helper"

# The platform super admin provisions a customer: the organization and its first
# admin in one step. The admin is invited, never given a password — the email link
# is the only way in.
class AdminOrganizationCreationTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @super_admin = users(:super_admin_user)
    ActionMailer::Base.deliveries.clear
  end

  def create_organization(overrides = {})
    perform_enqueued_jobs do
      post admin_organizations_path, params: {
        organization: { name: "Wharf Produce", time_zone: "Melbourne" }.merge(overrides.fetch(:organization, {})),
        user: { username: "wharfadmin", email: "wharf@example.com" }.merge(overrides.fetch(:user, {}))
      }
    end
  end

  test "the form is offered on the organizations list and reachable" do
    sign_in_as @super_admin

    get admin_organizations_path
    assert_response :success
    assert_select "a[href=?]", new_admin_organization_path, text: /New organization/

    get new_admin_organization_path
    assert_response :success
    assert_select "h1", text: /New organization/
    assert_select "input[name='organization[name]']"
    assert_select "input[name='user[username]']"
    assert_select "input[name='user[email]']"
    # No password is chosen here.
    assert_select "input[name='user[password]']", count: 0
  end

  test "creating one makes the organization and invites its first admin" do
    sign_in_as @super_admin

    assert_difference [ "Organization.count", "User.count" ] do
      assert_emails 1 do
        create_organization
      end
    end

    organization = Organization.find_by!(name: "Wharf Produce")
    assert_equal "Melbourne", organization.time_zone

    admin = User.find_by!(username: "wharfadmin")
    assert_equal organization, admin.organization
    assert admin.admin?
    assert admin.invited?, "no password until the invitation is accepted"
    assert_equal "wharf@example.com", ActionMailer::Base.deliveries.last.to.first

    assert_redirected_to admin_organization_path(organization)
    assert_match(/invitation sent to wharf@example.com/, flash[:notice])
  end

  test "the invited admin sets their own password and becomes usable" do
    sign_in_as @super_admin
    create_organization

    admin = User.find_by!(username: "wharfadmin")
    token = admin.generate_token_for(:invitation)

    get edit_invitation_path(token: token)
    assert_response :success

    patch invitation_path(token: token), params: {
      user: { password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*" }
    }
    # A freshly created admin is staff, so accepting takes them into the admin area.
    assert_redirected_to admin_dashboard_path

    admin.reload
    refute admin.invited?
    assert admin.authenticate("Secret1*3*5*")
  end

  test "the creation is recorded in the trail" do
    sign_in_as @super_admin

    assert_difference -> { AuditEvent.where(kind: "created").count }, 2 do
      create_organization
    end
  end

  test "a duplicate organization name creates nothing" do
    sign_in_as @super_admin

    assert_no_difference [ "Organization.count", "User.count" ] do
      create_organization(organization: { name: organizations(:acme).name })
    end

    assert_response :unprocessable_entity
    assert_select "li", text: /already been taken/i
  end

  test "a duplicate email creates neither the admin nor the organization" do
    sign_in_as @super_admin

    assert_no_difference [ "Organization.count", "User.count" ] do
      create_organization(organization: { name: "Second Co" }, user: { email: users(:verified_user).email })
    end

    assert_response :unprocessable_entity
    refute Organization.exists?(name: "Second Co"), "the organization is rolled back with the admin"
  end

  test "nothing is created when email cannot be sent" do
    sign_in_as @super_admin

    with_env("SMTP_USER" => nil, "SMTP_PASSWORD" => nil) do
      assert_no_difference [ "Organization.count", "User.count" ] do
        assert_no_emails { create_organization }
      end
    end

    assert_response :unprocessable_entity
    assert_match(/email isn't set up/i, response.body)
  end

  test "an organization admin cannot create organizations" do
    sign_in_as users(:admin_user)

    get new_admin_organization_path
    assert_redirected_to admin_root_path

    assert_no_difference "Organization.count" do
      post admin_organizations_path, params: {
        organization: { name: "Nope Co" },
        user: { username: "nope", email: "nope@example.com" }
      }
    end
    assert_redirected_to admin_root_path
  end
end
