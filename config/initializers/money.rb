# frozen_string_literal: true

# Money formatting for the project cash model. Amounts are stored in integer cents
# and only converted for display, so the rounding mode is pinned rather than left to
# a library default that has changed between releases.
Money.rounding_mode = BigDecimal::ROUND_HALF_UP
Money.locale_backend = :currency
