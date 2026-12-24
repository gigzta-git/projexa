# frozen_string_literal: true

require "test_helper"

# Public error pages carry the CashPlaner mark and a working contact address.
class PublicErrorPagesTest < ActionDispatch::IntegrationTest
  test "public error pages use the CashPlaner mark and contact inbox" do
    %w[404.html 422.html 500.html].each do |name|
      html = File.read(Rails.root.join("public", name))
      assert_match(/class="mark">\s*<svg[^>]*aria-label="CashPlaner mark"/, html, "#{name} should carry the Concept 1 mark")
      assert_match(/mailto:cashplaner@gmail\.com/, html, "#{name} should link to the CashPlaner inbox")
      assert_no_match(/support@example\.com/, html)
      assert_no_match(/class="mark">[PD]</, html)
    end
  end

  test "the rate-limit page links to the CashPlaner inbox" do
    html = File.read(Rails.root.join("app/views/errors/too_many_requests.html.erb"))
    assert_match(/mailto:cashplaner@gmail\.com/, html)
    assert_no_match(/please contact support\./, html)
  end
end
