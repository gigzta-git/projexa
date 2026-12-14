# frozen_string_literal: true

require "test_helper"

# The pagination default is set once, through the constant Pagy 43 expects. Using the
# deprecated accessor still works but warns on every boot — exactly the kind of noise
# that hides a real warning next to it.
class PagyConfigTest < ActiveSupport::TestCase
  test "the page size is set on the constant, not the deprecated accessor" do
    assert_equal 15, Pagy::OPTIONS[:limit]
  end
end
