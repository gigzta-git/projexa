# frozen_string_literal: true

require "test_helper"

class ProjectVariationTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Variation model #{SecureRandom.hex(3)}")
  end

  def build(attributes = {})
    @project.project_variations.new({
      description: "Extra facade glazing", amount_cents: 85_000_00,
      starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 5, 31), effect: "extend_pc"
    }.merge(attributes))
  end

  test "a valid variation defaults to Extend PC Date and has labels" do
    variation = build(effect: nil)
    variation.effect = nil
    assert_not variation.valid?
    assert_includes variation.errors[:effect], "is not included in the list"

    variation = @project.project_variations.new(description: "Glazing", amount_cents: 100_00,
                                                starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 3, 31))
    variation.save!
    assert_equal "extend_pc", variation.effect
    assert_equal "Extend PC Date", variation.effect_label
    assert_equal "01 Mar 27 → 31 Mar 27", variation.window_label

    hold = build(effect: "hold_pc")
    assert_equal "Hold PC Date", hold.effect_label
  end

  test "amount can be positive or negative but not zero" do
    assert build(amount_cents: 85_000_00).valid?
    assert build(amount_cents: -12_000_00).valid?

    zero = build(amount_cents: 0)
    assert_not zero.valid?
    assert_includes zero.errors[:amount_cents].join, "must be other than 0"
  end

  test "description, window and effect are required and the finish cannot precede the start" do
    missing = build(description: "", starts_on: nil, finishes_on: nil, effect: "sometimes")
    assert_not missing.valid?
    assert_includes missing.errors[:description], "can't be blank"
    assert_includes missing.errors[:starts_on], "can't be blank"
    assert_includes missing.errors[:finishes_on], "can't be blank"
    assert_includes missing.errors[:effect], "is not included in the list"

    backwards = build(starts_on: Date.new(2027, 5, 31), finishes_on: Date.new(2027, 3, 1))
    assert_not backwards.valid?
    assert_includes backwards.errors[:finishes_on].join, "on or after the start"
  end
end
