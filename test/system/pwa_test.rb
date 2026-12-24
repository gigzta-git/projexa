# frozen_string_literal: true

require "application_system_test_case"

# The service worker actually registers and takes control in a real browser.
class PwaSystemTest < ApplicationSystemTestCase
  test "the service worker registers and becomes active on the landing page" do
    visit root_path

    href = page.evaluate_script("document.querySelector('link[rel=\"manifest\"]')?.getAttribute('href')")
    assert_equal "/manifest.webmanifest", href

    active = page.evaluate_async_script(<<~JS)
      const done = arguments[0];
      if (!("serviceWorker" in navigator)) return done(false);
      const timeout = setTimeout(() => done(false), 8000);
      navigator.serviceWorker.ready.then((registration) => {
        clearTimeout(timeout);
        done(Boolean(registration.active));
      }).catch(() => {
        clearTimeout(timeout);
        done(false);
      });
    JS
    assert_equal true, active
  end
end
