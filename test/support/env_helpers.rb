# frozen_string_literal: true

# Environment flags (GST_REGISTERED, SMTP_USER, …) are read straight from ENV,
# so tests that switch one on and off need to set and restore it themselves.
module EnvHelpers
  def with_env(values)
    originals = values.keys.index_with { |key| ENV[key] }
    values.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    yield
  ensure
    originals.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end
end
