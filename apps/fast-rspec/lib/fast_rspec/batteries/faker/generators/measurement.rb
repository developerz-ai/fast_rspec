# frozen_string_literal: true

module Faker
  class Measurement < Base
    ALL = 'all'
    NONE = 'none'
    IRREGULAR_PLURALS = { 'foot' => 'feet', 'inch' => 'inches' }.freeze
    private_constant :IRREGULAR_PLURALS

    class << self
      # `amount` is a number, `ALL` for the bare plural or `NONE` for the bare singular.
      %i[height length volume weight metric_height metric_length metric_volume metric_weight].each do |unit|
        define_method(unit) { |amount: rand(10)| define_measurement_locale(amount, unit) }
      end

      private

      def define_measurement_locale(amount, unit)
        known = [ALL, NONE].include?(amount) || amount.is_a?(Integer) || amount.is_a?(Float)
        raise ArgumentError, 'invalid amount' unless known

        name = fetch("measurement.#{unit}")
        case amount
        when ALL then make_plural(name)
        when NONE then name
        else "#{amount} #{amount == 1 ? name : make_plural(name)}"
        end
      end

      def make_plural(text) = IRREGULAR_PLURALS.fetch(text) { "#{text}s" }
    end
  end
end
