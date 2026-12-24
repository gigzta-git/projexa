# frozen_string_literal: true

require "test_helper"

# The diagnostic rake task depends on this message building, so a broken From
# address or a deleted mailer is caught here rather than on a deploy.
class DiagnosticMailerTest < ActionMailer::TestCase
  test "the test message goes from the app's real from address" do
    mail = DiagnosticMailer.test_message(to: "someone@example.com")

    assert_equal [ "someone@example.com" ], mail.to
    assert_equal [ ENV.fetch("MAIL_FROM", "no-reply@example.com") ], mail.from
    assert_match(/CashPlaner email test/, mail.subject)
    assert_match(/If you can read this/, mail.body.to_s)
  end
end
