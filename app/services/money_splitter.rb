# frozen_string_literal: true

# Splits a total into whole cents across weights using the largest-remainder method:
# every cent lands in exactly one bucket and the parts always add back to the whole.
# Used wherever money is re-spread (a trade's months, a delay's stretch).
module MoneySplitter
  module_function

  # "1,234,567.89" → 123_456_789 cents. nil for anything that is not a number.
  def to_cents(value)
    return nil if value.nil?

    cleaned = value.to_s.strip.delete("^0-9.\-")
    return nil if cleaned.blank? || cleaned.in?([ "-", ".", "-." ])

    (BigDecimal(cleaned) * 100).round
  rescue ArgumentError, TypeError
    nil
  end

  # S-curve weights for `count` buckets: the cumulative smoothstep S(t) = 3t² − 2t³
  # sampled at the bucket boundaries, so the money starts slowly, spends fastest
  # through the middle and tails off at the finish. Sums to 1.
  def s_curve_weights(count)
    cumulative = ->(t) { t <= 0 ? 0.0 : t >= 1 ? 1.0 : t * t * (3 - 2 * t) }
    Array.new(count) { |index| cumulative.call((index + 1).to_f / count) - cumulative.call(index.to_f / count) }
  end

  def allocate(total_cents, weights)
    count = weights.size
    return [] if count.zero?

    total_cents = total_cents.to_i
    sign = total_cents.negative? ? -1 : 1
    absolute = total_cents.abs
    return Array.new(count, 0) if absolute.zero?

    weights = Array.new(count, 1.0) if weights.sum.to_f.zero?
    sum = weights.sum.to_f

    exact = weights.map { |weight| absolute * weight.to_f / sum }
    cents = exact.map(&:floor)
    remainder = absolute - cents.sum
    order = exact.each_with_index.sort_by { |value, index| [ -(value - value.floor), index ] }
    order.first(remainder).each { |(_, index)| cents[index] += 1 }
    cents.map { |value| value * sign }
  end
end
