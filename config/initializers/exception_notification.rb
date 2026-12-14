# frozen_string_literal: true

require Rails.root.join("lib/projexa/error_notifications")

# Production only. In development the error page is the notification; in test
# nothing must be delivered, and the middleware is not installed at all.
Projexa::ErrorNotifications.call.then do |notifier|
  next unless notifier.enabled?

  Rails.application.config.middleware.use ExceptionNotification::Rack,
                                          email: notifier.email_options,
                                          ignore_exceptions: Projexa::ErrorNotifications::IGNORED,
                                          # The same error repeating (a bad deploy, a bot hammering one
                                          # path) should not send a hundred emails: notify once per hour
                                          # per backtrace, and count the repeats in the next one.
                                          error_grouping: true,
                                          error_grouping_period: 1.hour
end
