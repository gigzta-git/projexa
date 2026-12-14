# frozen_string_literal: true

module Util
  # Parses the free-text "Recorded carton net weights" field into the decimal
  # array the column stores. Commas and whitespace separate numbers (the field's
  # own placeholder says "e.g. 6.1, 6.0, 5.9"), so `6,1` reads as 6 and 1.
  # Anything that isn't a plain decimal is handed back instead of being dropped:
  # the controller reports it to the assessor, who can then fix what they typed.
  #
  #   Util::NetWeightList.parse("6.1, 6.0")   # => [["6.1", "6.0"], []]
  #   Util::NetWeightList.parse("6.1 5.9kg")  # => [["6.1"], ["5.9kg"]]
  module NetWeightList
    module_function

    NUMBER = /\A\d+(?:\.\d+)?\z/

    # Values come back as strings: ActiveRecord casts them to BigDecimal without
    # the float noise that `to_f` would introduce.
    def parse(text)
      values = []
      rejected = []
      text.to_s.split(/[,\s]+/).each do |token|
        next if token.blank?

        NUMBER.match?(token) ? values << token : rejected << token
      end
      [ values, rejected ]
    end
  end
end
