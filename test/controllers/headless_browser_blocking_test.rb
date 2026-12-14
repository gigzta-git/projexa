# frozen_string_literal: true

require "test_helper"

class HeadlessBrowserBlockingTest < ActionDispatch::IntegrationTest
  test "normal user agents are allowed" do
    get sign_in_path, headers: {
      "HTTP_USER_AGENT" => "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36",
      "X-Test-Block-Bots" => "1"
    }

    assert_response :success
    refute_equal 403, response.status
  end

  test "headless chrome is blocked" do
    get sign_in_path, headers: {
      "HTTP_USER_AGENT" => "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) HeadlessChrome/120.0.0.0 Safari/537.36",
      "X-Test-Block-Bots" => "1"
    }

    assert_response :forbidden
    assert_equal "Automated access is not permitted.", response.body
  end

  test "puppeteer is blocked" do
    get sign_in_path, headers: {
      "HTTP_USER_AGENT" => "Puppeteer/1.0.0",
      "X-Test-Block-Bots" => "1"
    }

    assert_response :forbidden
  end

  test "phantomjs is blocked" do
    get sign_in_path, headers: {
      "HTTP_USER_AGENT" => "PhantomJS/2.1.1",
      "X-Test-Block-Bots" => "1"
    }

    assert_response :forbidden
  end
end
