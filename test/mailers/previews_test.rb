# frozen_string_literal: true

require "test_helper"

# Every preview under test/mailers/previews is code someone will click, and a
# preview that raises is a broken page in development. Render them all.
class MailerPreviewsTest < ActionMailer::TestCase
  Dir[Rails.root.join("test/mailers/previews/*_preview.rb")].sort.each do |path|
    preview_class = File.basename(path, ".rb").camelize.constantize

    (preview_class.instance_methods(false).sort).each do |action|
      test "#{preview_class}##{action} renders an email" do
        returned = preview_class.new.public_send(action)
        # Mailers hand back a delivery proxy; Rails' preview controller renders
        # the message inside it.
        mail = returned.respond_to?(:message) ? returned.message : returned

        assert_kind_of Mail::Message, mail
        assert mail.to.present?, "the preview has no recipient"
        assert mail.subject.present?, "the preview has no subject"
        assert (mail.multipart? || mail.body.to_s.present?), "the preview has no body"
      end
    end
  end
end
