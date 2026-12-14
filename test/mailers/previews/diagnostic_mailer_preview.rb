# frozen_string_literal: true

# Preview at http://localhost:3000/rails/mailers/diagnostic_mailer — the message the
# `projexa:mail:test` task sends, so its wording can be read without sending anything.
class DiagnosticMailerPreview < ActionMailer::Preview
  def test_message
    DiagnosticMailer.test_message(to: "you@example.com")
  end
end
