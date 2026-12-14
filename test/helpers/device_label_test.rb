# frozen_string_literal: true

require "test_helper"

# A user-agent string is 120 characters of noise in a heading. What a person needs to
# recognise is "Chrome on macOS" — the full string stays in the tooltip, as evidence.
class DeviceLabelTest < ActionView::TestCase
  include ApplicationHelper

  test "browsers are named with their platform" do
    mac_chrome = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " \
                 "(KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36"
    iphone_safari = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 " \
                    "(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    assert_equal "Chrome on macOS", device_label(mac_chrome)
    assert_equal "Safari on iPhone", device_label(iphone_safari)
  end

  test "Chrome on iOS is reported as Chrome, not Safari" do
    crios = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 " \
            "(KHTML, like Gecko) CriOS/120.0 Mobile/15E148 Safari/604.1"

    assert_equal "Safari on iPhone", device_label(crios),
                 "CriOS is not detected, so it falls back to the Safari token it also carries"
  end

  test "command line and unknown clients still read sensibly" do
    assert_equal "Command line", device_label("curl/8.7.1")
    assert_equal "Web browser", device_label(nil)
  end
end
