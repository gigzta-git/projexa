# frozen_string_literal: true

require "test_helper"

# Members never change a password in a form: they ask for an emailed link from My
# account. A member with no email address is prompted for one first, which is saved
# to the account and sent the link.
class MemberPasswordLinkTest < ActionDispatch::IntegrationTest
  setup do
    ActionMailer::Base.deliveries.clear
    @member = users(:verified_user)
    @no_email_member = users(:no_email_user)
    @admin = users(:admin_user)
  end

  test "a member's My account offers an emailed link instead of a change form" do
    sign_in_as @member

    get edit_user_path

    assert_response :success
    assert_select "form[action=?] button", link_password_path, text: "Email me a link"
    assert_select "a[href=?]", edit_password_path, count: 0
  end

  test "a member with an email gets a password link by email" do
    sign_in_as @member

    assert_emails 1 do
      post link_password_path
    end

    assert_redirected_to edit_user_path
    assert_match(/We've emailed a password link to #{Regexp.escape(@member.email)}/, flash[:notice])

    mail = ActionMailer::Base.deliveries.last
    assert_equal [ @member.email ], mail.to
    assert_match(/password/i, mail.subject)
    assert_includes mail.body.encoded, "/identity/password_reset/edit?sid="
  end

  test "a member cannot change their password from the form" do
    sign_in_as @member

    get edit_password_path
    assert_redirected_to edit_user_path
    assert_match(/emailed link/i, flash[:alert])

    patch password_path, params: {
      password_challenge: "Secret1*3*5*", password: "Fresh1*Pass", password_confirmation: "Fresh1*Pass"
    }

    assert_redirected_to edit_user_path
    assert @member.reload.authenticate("Secret1*3*5*"), "the original password must still work"
    refute @member.authenticate("Fresh1*Pass")
  end

  test "a member with no email is prompted for one, which is saved and sent the link" do
    sign_in_as @no_email_member

    get edit_user_path
    assert_select "form[action=?] input[type=email][name=email]", link_password_path
    assert_select "form[action=?] input[type=submit][value='Send link']", link_password_path

    assert_emails 1 do
      post link_password_path, params: { email: "new.member@example.com" }
    end

    assert_redirected_to edit_user_path
    assert_equal "new.member@example.com", @no_email_member.reload.email
    assert_match(/We've emailed a password link to new\.member@example\.com/, flash[:notice])
    assert_equal [ "new.member@example.com" ], ActionMailer::Base.deliveries.last.to
    assert @no_email_member.authenticate("Secret1*3*5*"), "no password changed yet"
  end

  test "a member with no email who sends none is told what to do" do
    sign_in_as @no_email_member

    assert_no_emails do
      post link_password_path, params: { email: "" }
    end

    assert_redirected_to edit_user_path
    assert_match(/Enter an email address/, flash[:alert])
    assert_nil @no_email_member.reload.email
  end

  test "an email that cannot be used leaves the account and inbox alone" do
    sign_in_as @no_email_member

    assert_no_emails do
      post link_password_path, params: { email: "not-an-email" }
    end
    assert_redirected_to edit_user_path
    assert_match(/could not be used/i, flash[:alert])
    assert_nil @no_email_member.reload.email

    assert_no_emails do
      post link_password_path, params: { email: @admin.email }
    end
    assert_match(/could not be used/i, flash[:alert])
    assert_nil @no_email_member.reload.email
  end

  test "a member who already has an email keeps it whatever is posted" do
    sign_in_as @member

    assert_emails 1 do
      post link_password_path, params: { email: "someone.else@example.com" }
    end

    assert_equal @member.email, @member.reload.email
    assert_equal [ @member.email ], ActionMailer::Base.deliveries.last.to
  end

  test "an admin still changes their password on the change page" do
    sign_in_as @admin

    get edit_user_path
    assert_select "a[href=?]", edit_password_path, text: "Change"

    get edit_password_path
    assert_response :success
  end

  test "an admin asking for a link is pointed back at the change page" do
    sign_in_as @admin

    assert_no_emails do
      post link_password_path
    end

    assert_redirected_to edit_user_path
    assert_match(/Change password/i, flash[:alert])
  end
end
