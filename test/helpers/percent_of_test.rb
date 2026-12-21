# frozen_string_literal: true

require "test_helper"

# Percentages in the Summary should not round small non-zero values down to 0%.
class PercentOfTest < ActionView::TestCase
  include ApplicationHelper

  test "normal percentages keep one decimal" do
    assert_equal "25%", percent_of(250, 1_000)
    assert_equal "0.2%", percent_of(200, 100_000)
    assert_equal "100%", percent_of(1_000, 1_000)
  end

  test "small non-zero percentages keep enough decimals to stay accurate" do
    assert_equal "0.19%", percent_of(19, 10_000)
    assert_equal "0.1907%", percent_of(190_704, 100_000_000)
    assert_equal "0.04%", percent_of(40, 100_000)
    assert_equal "0.0159%", percent_of(159, 1_000_000)
    assert_equal "−0.0159%", percent_of(-159, 1_000_000)
    assert_equal "0.0004%", percent_of(4, 1_000_000)
    assert_equal "<0.0001%", percent_of(4, 10_000_000)
    assert_equal "−<0.0001%", percent_of(-4, 10_000_000)
  end

  test "percentage input values trim trailing zeroes" do
    assert_equal "21.428571", percent_input_value(150_000_00, 700_000_00)
    assert_equal "20", percent_input_value(20_000_00, 100_000_00)
    assert_equal "", percent_input_value(0, 700_000_00)
    assert_equal "", percent_input_value(100, 0)
  end

  test "zero amounts or totals show a dash" do
    assert_equal "—", percent_of(0, 100_000)
    assert_equal "—", percent_of(50, 0)
  end
end
