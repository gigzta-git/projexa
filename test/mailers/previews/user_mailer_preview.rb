# frozen_string_literal: true

# Preview all emails at http://localhost:3000/rails/mailers/user_mailer
class UserMailerPreview < ActionMailer::Preview
  def password_reset
    UserMailer.with(user: preview_user).password_reset
  end

  # The mail a self-serve sign-up receives; its link is what makes the trial usable,
  # so it is worth being able to look at without creating an account.
  def email_verification
    user = preview_user
    user.email_verification_required_at ||= Time.current
    UserMailer.with(user: user).email_verification
  end

  private

  def preview_user
    User.first || User.new(email: "larry@example.com", username: "Larry",
                           organization: Organization.first)
  end
end
