require "test_helper"

# Chrome 158 rejects Capybara 3.40's CDP storage clear: reset! ends with
#   Storage.clearDataForOrigin(origin: "*")
# and "*" is no longer a valid origin, so every test passes its assertions and
# then errors in teardown with "invalid argument: * is not a valid URL".
#
# By the time that call runs, reset! has already switched windows, cleared
# cookies (delete_all_cookies) and navigated to about:blank, so the only thing
# skipped is the CDP storage sweep. Ignore just that error, and only that error,
# until Capybara ships a fix (3.40.0 is currently the newest release).
Capybara::Selenium::Driver::ChromeDriver.prepend(Module.new do
  def reset!
    super
  rescue Selenium::WebDriver::Error::InvalidArgumentError => error
    raise unless error.message.include?("is not a valid URL")
  end
end)

# Chrome 158 sometimes answers an element command with
#   unknown error: Node with given id does not belong to the document
# instead of a stale-element error, when a navigation replaces the node between
# Capybara finding it and asking about it (text, visibility, click — all of it).
# Capybara retries stale-element errors and nothing else, so translate this one
# where every response is built: then the query simply re-runs against the new
# page, and the test still fails if the text or element never appears.
Selenium::WebDriver::Remote::Response.prepend(Module.new do
  private

  def assert_ok
    super
  rescue Selenium::WebDriver::Error::UnknownError => error
    raise unless error.message.include?("Node with given id does not belong to the document")

    raise Selenium::WebDriver::Error::StaleElementReferenceError, error.message
  end
end)

Capybara.register_driver :selenium_mobile do |app|
  options = Selenium::WebDriver::Chrome::Options.new
  options.add_argument("--headless")
  options.add_argument("--disable-gpu")
  options.add_argument("--no-sandbox")
  options.add_argument("--disable-dev-shm-usage")
  options.add_argument("--user-agent=Mozilla/5.0 (iPhone; CPU iPhone OS 13_2_3 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/13.0.3 Mobile/15E148 Safari/604.1")

  Capybara::Selenium::Driver.new(app, browser: :chrome, options: options)
end

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 1400 ]

  # Safety net: system tests must never touch Google Cloud Storage. Uploads go
  # to the local Disk service (config/environments/test.rb sets the :test
  # service, defined as Disk in config/storage.yml). Fail loudly if that ever
  # changes, so a misconfiguration can't silently push test blobs to GCS.
  setup do
    service = ActiveStorage::Blob.service
    service_name = service.try(:name) || service.class.name
    unless service.is_a?(ActiveStorage::Service::DiskService)
      raise "Active Storage must use the Disk service in tests, got #{service_name}. " \
            "Check config.active_storage.service in config/environments/test.rb."
    end

    # Remember what was already stored so teardown only removes this test's work.
    @blob_keys_before = ActiveStorage::Blob.pluck(:key).to_set
  end

  # Clean up anything created during the test. System tests run against a real
  # server (not wrapped in the fixture transaction), so blobs persist to the DB
  # and the Disk service writes files to tmp/storage.
  #
  # Only THIS test's blobs are purged. Purging every blob (and wiping the whole
  # storage root) also destroys work belonging to any other suite sharing the test
  # database — a model test that uploads and then asserts its blob exists fails
  # with "blob should exist before destroy" if a system test tears down at the
  # wrong moment.
  teardown do
    ActiveStorage::Blob.where.not(key: @blob_keys_before.to_a).find_each(&:purge)

    service = ActiveStorage::Blob.service
    if service.is_a?(ActiveStorage::Service::DiskService) && service.root.to_s.include?("tmp")
      keep = ActiveStorage::Blob.pluck(:key).to_set
      Dir.glob(File.join(service.root, "**", "*")).each do |entry|
        next if File.directory?(entry)
        next if keep.include?(File.basename(entry))

        FileUtils.rm_f(entry)
      end
    end
  end

  # Final safety sweep: after the whole suite finishes, make sure the Disk
  # service root is empty so test blobs never accumulate across runs (covers
  # any files left by server-thread/upload races that teardown couldn't catch).
  Minitest.after_run do
    service = ActiveStorage::Blob.service
    if service.is_a?(ActiveStorage::Service::DiskService) && service.root.to_s.include?("tmp")
      Dir.glob(File.join(service.root, "*")).each { |entry| FileUtils.rm_rf(entry) }
    end
  end

  def js_click(element)
    page.execute_script("arguments[0].click();", element)
  end

  def sign_in_as(user)
    # Use the actual sign-in flow instead of cookie manipulation.
    visit sign_in_url

    # Sign in by username (always present; email is optional). The dev form may
    # pre-fill a value, so set the field explicitly.
    fill_in "Email or username", with: user.username
    fill_in "Password", with: "Secret1*3*5*"

    click_button "Sign in"

    complete_two_factor(user) if user.two_factor_required? || user.two_factor_enabled?

    # Wait for sign-in to complete by asserting we've left the sign-in page.
    # This is more reliable than checking the flash message, which can auto-dismiss
    # before Capybara gets a chance to check it.
    assert_no_current_path sign_in_path, wait: 10
  end

  # Complete the pending 2FA setup/challenge after the password step.
  def complete_two_factor(user)
    if page.has_selector?("h1", text: "Set up two-factor authentication", wait: 5)
      user.reload
      secret = user.ensure_two_factor_secret!
      fill_in "6-digit code from your authenticator app", with: ROTP::TOTP.new(secret).now
      click_button "Verify and enable"
      assert_selector "h1", text: "Save your recovery codes", wait: 5
      click_link "Continue to CashPlaner"
    elsif page.has_selector?("h1", text: "Two-factor authentication", wait: 5)
      user.reload
      user.update_column(:two_factor_last_used_at, 1.minute.ago)
      fill_in "Authentication code or recovery code", with: ROTP::TOTP.new(user.two_factor_secret).now
      click_button "Verify"
    end
  end
end
