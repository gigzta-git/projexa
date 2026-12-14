# frozen_string_literal: true

require "application_system_test_case"

# Every password field carries the show/hide eye — including the ones outside
# sign-in, where a typo means a failed invitation or a locked-out account.
class PasswordToggleTest < ApplicationSystemTestCase
  test "the eye reveals the password on the invitation screen" do
    org = organizations(:acme)
    invitee = org.users.create!(email: "joining@example.com", username: "joining",
                                role: :member, invited_at: Time.current)
    visit edit_invitation_path(token: invitee.generate_token_for(:invitation))

    fill_in "Password", with: "Secret1*3*5*"
    assert_equal "password", find_field("Password")[:type]

    within("div[data-password-field='password']") { find("button[aria-label='Show password']").click }

    assert_equal "text", find_field("Password")[:type]
    assert_equal "Secret1*3*5*", find_field("Password").value
  end

  test "the two fields on sign-up toggle independently" do
    visit sign_up_path

    fill_in "Password", with: "Secret1*3*5*"
    within("div[data-password-field='password']") { find("button[aria-label='Show password']").click }

    assert_equal "text", find_field("Password")[:type]
    assert_equal "password", find_field("Confirm password")[:type]
  end
end
