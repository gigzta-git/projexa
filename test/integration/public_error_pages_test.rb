# frozen_string_literal: true

require "test_helper"

# Public error pages carry the DoshDeck mark and a working contact address.
class PublicErrorPagesTest < ActionDispatch::IntegrationTest
  test "public error pages use the DoshDeck mark and contact inbox" do
    %w[404.html 422.html 500.html].each do |name|
      html = File.read(Rails.root.join("public", name))
      assert_match(/class="mark">D</, html, "#{name} should carry the D mark")
      assert_match(/mailto:doshdeck@gmail\.com/, html, "#{name} should link to the DoshDeck inbox")
      assert_no_match(/support@example\.com/, html)
      assert_no_match(/class="mark">P</, html)
    end
  end

  test "the rate-limit page links to the DoshDeck inbox" do
    html = File.read(Rails.root.join("app/views/errors/too_many_requests.html.erb"))
    assert_match(/mailto:doshdeck@gmail\.com/, html)
    assert_no_match(/please contact support\./, html)
  end
end
