# frozen_string_literal: true

# Refuse to boot an environment that stores uploads in GCS without naming the
# bucket. config/storage.yml cannot do this itself: it is rendered whole by every
# environment, including the test environment, which uses the Disk service and
# has no bucket — a raise there failed the whole suite in CI.
Rails.application.config.after_initialize do
  Util::StorageBucket.verify!
end
