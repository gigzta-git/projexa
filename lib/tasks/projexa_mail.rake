# frozen_string_literal: true

namespace :projexa do
  namespace :mail do
    desc "Show whether email is configured, and send a test message: bin/rails 'projexa:mail:test[you@example.com]'"
    task :test, [ :to ] => :environment do |_task, args|
      unless Projexa::MailSettings.configured?
        puts "Email is NOT configured. Missing: #{Projexa::MailSettings.missing.join(', ')}"
        puts Projexa::MailSettings.delivery_note
        exit 1
      end

      to = args[:to].presence || ENV["TEST_EMAIL"].presence
      abort "Pass an address: bin/rails 'projexa:mail:test[you@example.com]'" if to.blank?

      DiagnosticMailer.test_message(to: to).deliver_now
      puts "Sent a test message to #{to} from #{Projexa::MailSettings.from_header}."
    end
  end
end
