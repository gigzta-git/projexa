# frozen_string_literal: true

require "test_helper"

# Every administrator change to a person or to the organization's own settings leaves
# a row in the trail, and a person deleted still has a row naming them.
class AdminActivityRecordingTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    sign_in_as @admin
  end

  test "adding a person is recorded" do
    assert_difference -> { AuditEvent.where(kind: "created").count }, 1 do
      post admin_users_path, params: {
        user: {
          username: "trailuser",
          email: "trail@example.com",
          password: "Secret1*3*5*",
          password_confirmation: "Secret1*3*5*",
          role: "member"
        }
      }
    end

    event = AuditEvent.where(kind: "created").last
    assert_equal "trailuser", event.auditable.username
    assert_equal @admin, event.user
  end

  test "changing a person is recorded" do
    member = users(:verified_user)

    assert_difference -> { AuditEvent.where(kind: "updated").count }, 1 do
      patch admin_user_url(member), params: { user: { role: "admin" } }
    end

    event = AuditEvent.where(kind: "updated").last
    assert_equal member, event.auditable
  end

  test "deleting a person is recorded before the row goes" do
    member = users(:verified_user)
    member_id = member.id

    assert_difference -> { AuditEvent.where(kind: "deleted").count }, 1 do
      delete admin_user_url(member)
    end

    event = AuditEvent.where(kind: "deleted").last
    assert_equal member_id, event.auditable_id
    assert_equal "User", event.auditable_type
  end

  test "toggling a role is recorded as an update" do
    member = users(:verified_user)

    assert_difference -> { AuditEvent.where(kind: "updated").count }, 1 do
      patch toggle_role_admin_user_path(member)
    end
  end

  test "a settings change is recorded against the organization" do
    assert_difference -> { AuditEvent.where(kind: "updated", auditable_type: "Organization").count }, 1 do
      patch admin_organization_settings_path, params: { organization: { time_zone: "Perth" } }
    end
  end

  test "an audit row that cannot be written is swallowed, not raised" do
    member = users(:verified_user)

    # An audit row is worth less than the action it describes: a failed insert is
    # logged and dropped, never handed back to the caller.
    AuditEvent.stub(:create!, ->(**) { raise "audit is down" }) do
      assert_nil AuditEvent.record!(auditable: member, kind: "updated")
    end
  end
end
