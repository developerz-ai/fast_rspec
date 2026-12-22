# frozen_string_literal: true

module FastRspec
  module Batteries
    module Faker
      # Check digit arithmetic shared by the generators.
      module Checksums
        module_function

        def digits(number) = number.to_s.each_char.map(&:to_i)

        def weighted_sum(digits, weights) = digits.zip(weights).sum { |digit, weight| digit * weight.to_i }

        # The digit that completes `number` under the Luhn algorithm.
        def luhn(number)
          sum = digits(number).reverse.each_with_index.sum do |digit, index|
            index.even? ? (digit * 2).digits.sum : digit
          end
          -sum % 10
        end

        # Digits and letters as one integer, a letter counting from A = 10, as ISO 7064 reads them.
        def alphanumeric_value(text) = text.upcase.gsub(/[A-Z]/) { |letter| (letter.ord - 55).to_s }.to_i

        # GS1 weights: 3 and 1 alternately, 3 on the last digit.
        def gs1(number)
          -digits(number).reverse.each_with_index.sum { |digit, index| index.even? ? digit * 3 : digit } % 10
        end
      end
    end
  end
end
