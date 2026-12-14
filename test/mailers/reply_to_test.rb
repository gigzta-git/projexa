# frozen_string_literal: true

require "test_helper"

# The app can send from an address nobody reads (admin@example.com) and have the
# reply land somewhere real, without changing the From people see.
class ReplyToTest < ActionMailer::TestCase
  test "MAIL_REPLY_TO becomes the reply address" do
    with_env("MAIL_REPLY_TO" => "projexa.mail@gmail.com") do
      load Rails.root.join("app/mailers/application_mailer.rb")

      mail = DiagnosticMailer.test_message(to: "someone@example.com")

      assert_equal [ "projexa.mail@gmail.com" ], mail.reply_to
      assert_equal [ ENV.fetch("MAIL_FROM", "no-reply@example.com") ], mail.from
    ensure
      load Rails.root.join("app/mailers/application_mailer.rb")
    end
  end

  test "an invitation replies to the inviter's organization, not to us" do
    with_env("MAIL_REPLY_TO" => "projexa.mail@gmail.com") do
      load Rails.root.join("app/mailers/application_mailer.rb")

      user = User.new(email: "replyto@example.com", username: "replyto", role: :member,
                      organization: organizations(:acme), invited_at: Time.current)
      mail = InvitationMailer.invite(user)

      assert_equal [ "projexa.mail@gmail.com" ], mail.reply_to
    ensure
      load Rails.root.join("app/mailers/application_mailer.rb")
    end
  end
end
