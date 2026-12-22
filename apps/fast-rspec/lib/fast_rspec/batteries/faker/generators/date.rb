# frozen_string_literal: true

require 'date'
require 'time'

module Faker
  class Date < Base
    DAYS_OF_WEEK = %i[sunday monday tuesday wednesday thursday friday saturday].freeze

    class << self
      def between(from:, to:) = rand_in_range(get_date_object(from), get_date_object(to))

      def between_except(from:, to:, excepted:)
        raise ArgumentError, 'From date, to date and excepted date must not be the same' if from == to && to == excepted

        excepted = get_date_object(excepted)
        loop do
          date = between(from: from, to: to)
          break date.to_date if date != excepted
        end
      end

      def forward(from: ::Date.today, days: 365)
        start = get_date_object(from)
        between(from: start + 1, to: start + days).to_date
      end

      def backward(days: 365)
        today = ::Date.today
        between(from: today - days, to: today - 1).to_date
      end

      # Date#<< clamps February 29th to the 28th in years without one.
      def birthday(min_age: 18, max_age: 65)
        today = ::Date.today
        between(from: today << (12 * max_age), to: today << (12 * min_age)).to_date
      end

      def in_date_period(month: nil, year: ::Date.today.year)
        between(from: ::Date.new(year, month || 1, 1), to: ::Date.new(year, month || 12, -1)).to_date
      end

      def on_day_of_week_between(day:, from:, to:)
        weekdays = weekday_numbers([day].flatten)
        from = get_date_object(from)
        to = get_date_object(to)
        date = rand_in_range(from, to)
        return date if weekdays.include?(date.wday)

        closest_within(from, to, date + (sample(weekdays) - date.wday))
      end

      private

      def weekday_numbers(days)
        raise ArgumentError, 'Day of week cannot be empty' if days.empty?

        days.map do |day|
          DAYS_OF_WEEK.index(day.to_sym.downcase) || raise(ArgumentError, "#{day} is not a valid day of the week")
        end
      end

      # Moves a date that left the range back into it, by whole weeks.
      def closest_within(from, to, date)
        date += 7 if date < from
        date -= 7 if date > to
        return date if date.between?(from, to)

        raise ArgumentError, "There is no #{DAYS_OF_WEEK[date.wday].capitalize} between #{from} and #{to}. " \
                             'Increase the from/to date range or choose a different day of the week.'
      end

      def get_date_object(date)
        date = ::Date.parse(date) if date.is_a?(::String)
        date.respond_to?(:to_date) ? date.to_date : date
      end
    end
  end

  class Time < Base
    TIME_RANGES = {
      all: (0..23),
      day: (9..17),
      night: (18..23),
      morning: (6..11),
      afternoon: (12..17),
      evening: (17..21),
      midnight: (0..4)
    }.freeze

    class << self
      def between(from:, to:, format: nil)
        time_with_format(rand_in_range(get_time_object(from), get_time_object(to)), format)
      end

      def between_dates(from:, to:, period: :all, format: nil)
        at_random_time(Faker::Date.between(from: from, to: to), period, format)
      end

      def forward(days: 365, period: :all, format: nil)
        at_random_time(Faker::Date.forward(days: days), period, format)
      end

      def backward(days: 365, period: :all, format: nil)
        at_random_time(Faker::Date.backward(days: days), period, format)
      end

      private

      def at_random_time(date, period, format)
        raise ArgumentError, 'invalid period' unless TIME_RANGES.key?(period)

        hour = sample(TIME_RANGES[period].to_a)
        minute, second = Array.new(2) { sample((0..59).to_a) }
        time_with_format(::Time.local(date.year, date.month, date.day, hour, minute, second), format)
      end

      def time_with_format(time, format)
        format.nil? ? time : FastRspec::Batteries::Faker::Translations.localize(time, format)
      end

      # ActiveSupport's String#to_time wins over ours, as upstream.
      def get_time_object(time)
        return time.to_time if time.respond_to?(:to_time)

        time.is_a?(::String) ? ::Time.parse(time) : time
      end
    end
  end
end
