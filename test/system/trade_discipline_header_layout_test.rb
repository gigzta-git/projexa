# frozen_string_literal: true

require "application_system_test_case"

# The search field, Search button and Add trade button on a discipline page share
# one bottom edge and height.
class TradeDisciplineHeaderLayoutTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Discipline header #{SecureRandom.hex(3)}", currency: "AUD")
    @discipline = @project.trade_disciplines.find_by!(code: "structure")
  end

  teardown do
    @project&.destroy
  end

  test "the search field, Search button and Add trade button line up" do
    sign_in_as @admin
    visit project_trade_discipline_path(@project, @discipline)

    rects = page.evaluate_script(<<~JS)
      (() => {
        const rect = (el) => {
          const r = el.getBoundingClientRect()
          return { top: r.top, bottom: r.bottom, height: r.height }
        }
        const form = document.querySelector("main form[action*='/trade_disciplines/']")
        return {
          input: rect(form.querySelector("input[type=search]")),
          search: rect(form.querySelector("input[type=submit]")),
          add: rect(Array.from(document.querySelectorAll("main a")).find((a) => a.textContent.trim() === "Add trade"))
        }
      })()
    JS

    %w[input search add].each do |key|
      assert_in_delta rects["input"]["bottom"], rects[key]["bottom"], 1.0,
                      "#{key} bottom should line up with the search field (#{rects.inspect})"
      assert_in_delta rects["input"]["height"], rects[key]["height"], 1.0,
                      "#{key} height should match the search field (#{rects.inspect})"
    end
  end
end
