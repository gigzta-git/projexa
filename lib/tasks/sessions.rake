# frozen_string_literal: true

namespace :sessions do
  desc "Delete sessions past their inactivity expiry"
  task purge_expired: :environment do
    count = SessionPurge.call
    Rails.logger.info "[sessions:purge_expired] deleted #{count} expired session(s)"
    puts "Deleted #{count} expired session(s)."
  end
end
