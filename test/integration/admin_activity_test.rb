# frozen_string_literal: true

require "test_helper"

# The organization's activity trail: who changed which record, filterable by person,
# kind and date — and never wider than the organization itself.
class AdminActivityTest < ActionDispatch::IntegrationTest
  setup do
    @organization = organizations(:acme)
    @admin = users(:admin_user)
    @member = users(:verified_user)
  end

  def record!(auditable:, kind:, user: @admin, at: Time.current)
    AuditEvent.record!(auditable: auditable, kind: kind, user: user, at: at)
  end

  test "the page lists the organization's activity, newest first" do
    old = record!(auditable: @member, kind: "created", at: 3.days.ago)
    recent = record!(auditable: @member, kind: "updated", at: 1.hour.ago)

    sign_in_as @admin
    get admin_activity_index_path

    assert_response :success
    assert_select "li", text: /#{@admin.username}/
    positions = [ recent, old ].map { |event| response.body.index(event.description) }
    assert positions.all?, "both events should be listed"
    assert_operator positions.first, :<, positions.last, "newest first"
  end

  test "it filters by person" do
    record!(auditable: @member, kind: "created", user: @admin)
    record!(auditable: @member, kind: "created", user: @member)

    sign_in_as @admin
    get admin_activity_index_path, params: { user_id: @member.id }

    assert_response :success
    assert_select "li", text: /#{@member.username}/
    assert_select "li", text: /#{@admin.username}/, count: 0
  end

  test "it filters by kind" do
    record!(auditable: @member, kind: "created")
    record!(auditable: @member, kind: "deleted")

    sign_in_as @admin
    get admin_activity_index_path, params: { kind: "deleted" }

    assert_response :success
    assert_select "span", text: "deleted"
    assert_select "span", text: "created", count: 0
  end

  test "it filters by date, and a single day keeps that day" do
    inside = record!(auditable: @member, kind: "created", at: Date.yesterday.noon)
    outside = record!(auditable: @member, kind: "created", at: 10.days.ago)

    sign_in_as @admin
    get admin_activity_index_path, params: { from: Date.yesterday.to_s, to: Date.yesterday.to_s }

    assert_response :success
    assert_match inside.description, response.body
    assert_no_match(/#{Regexp.escape(outside.created_at.strftime("%-d %b %Y"))}/, response.body)
  end

  test "a rubbish date is ignored rather than raising" do
    record!(auditable: @member, kind: "created")

    sign_in_as @admin
    get admin_activity_index_path, params: { from: "not-a-date", to: "also-not" }

    assert_response :success
  end

  test "another organization's activity is not visible" do
    outsider = users(:other_user)
    AuditEvent.record!(auditable: outsider, kind: "created", user: outsider)

    sign_in_as @admin
    get admin_activity_index_path

    assert_response :success
    assert_select "li", text: /#{outsider.username}/, count: 0
  end

  test "the organization's own settings change is visible even with no actor" do
    AuditEvent.record!(auditable: @organization, kind: "updated", user: nil)

    sign_in_as @admin
    get admin_activity_index_path

    assert_response :success
    assert_select "li", text: /#{Regexp.escape(@organization.name)}/
  end

  test "a member cannot see the trail" do
    sign_in_as @member
    get admin_activity_index_path

    assert_redirected_to root_path
  end
end
