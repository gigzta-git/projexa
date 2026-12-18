# frozen_string_literal: true

require "application_system_test_case"

# On mobile the trade lists stack and wrap their text instead of running off
# the right side of the screen.
class TradeDisciplinesMobileLayoutTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Mobile trades #{SecureRandom.hex(3)}", currency: "AUD")
    @discipline = @project.trade_disciplines.find_by!(code: "structure")
    @trade = @discipline.trades.create!(name: "Precast Concrete Panels", starts_on: Date.new(2026, 7, 24),
                                       finishes_on: Date.new(2027, 2, 16))
    @trade.set_cost!(amount_cents: 345_140_72)
  end

  teardown do
    @project&.destroy
  end

  test "trade rows wrap on mobile without overflowing the page" do
    sign_in_as @admin

    resize_to(390, 800) do
      visit project_trade_disciplines_path(@project, query: "Precast")

      assert_selector "details[open] a", text: "Precast Concrete Panels", visible: true
      overflow = page.evaluate_script("document.documentElement.scrollWidth - window.innerWidth")
      assert_operator overflow, :<=, 1, "the page should not scroll horizontally"
      right = page.evaluate_script(
        "document.querySelector('.trade-list-table a').getBoundingClientRect().right"
      )
      assert_operator right, :<=, 390, "the trade row should stay within the screen"
    end
  end

  private

  def resize_to(width, height)
    original = page.current_window.size
    page.current_window.resize_to(width, height)
    yield
  ensure
    page.current_window.resize_to(*original) if original
  end
end
