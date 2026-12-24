class UserMailer < ApplicationMailer
  # Sent on sign-up. The link is the only thing standing between a throwaway address
  # and an account.
  def email_verification
    @user = params[:user]
    @verify_url = verify_email_url(token: @user.generate_token_for(:email_verification))
    @organization = @user.organization

    mail to: @user.email, subject: "Confirm your email for CashPlaner", reply_to: ENV["MAIL_REPLY_TO"].presence
  end

  def password_reset
    @user = params[:user]
    @signed_id = @user.generate_token_for(:password_reset)

    mail to: @user.email, subject: "Reset your CashPlaner password"
  end
end
