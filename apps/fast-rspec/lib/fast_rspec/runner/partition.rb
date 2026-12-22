# frozen_string_literal: true

module FastRspec
  module Runner
    # One machine's part of a suite that several machines run together, as in `2/5`. They cannot
    # talk to each other, so each works out all parts and takes its own. What goes into that must be
    # the same everywhere: neither the seed nor the number of cores, and the same runtime log.
    class Partition
      VARIABLE = 'FAST_RSPEC_PARTITION'
      PATTERN = %r{\A([1-9]\d*)/([1-9]\d*)\z}

      # What the environment asks for, or nil. Only this run is meant, and nothing its tests start.
      def self.take
        value = ENV.delete(VARIABLE)
        @taken = new(value) unless value.to_s.empty?
      end

      def self.taken? = !@taken.nil?

      def self.valid?(value)
        number, count = value.match(PATTERN)&.captures&.map(&:to_i)
        !number.nil? && number <= count
      end

      def initialize(value)
        @name = value
        abort "fast_rspec: #{VARIABLE} is #{value.inspect}, not a part such as 2/5" unless self.class.valid?(value)

        @number, @count = value.split('/').map(&:to_i)
      end

      # The items of this part. The block returns an item's Group and the names of its tests.
      def select(items, log = RuntimeLog.default, &)
        groups, tests = items.map(&).transpose
        return items unless groups

        parts = divide(groups, costs(groups, tests, log))
        mine = parts[@number - 1]
        plan = digest(parts.map { |part| part.map { |index| groups[index].to_a } })
        Runner.say "partition #{@name}, #{mine.size} of #{items.size} test classes or top-level groups " \
                   "(plan #{plan}, the same for every partition)"
        items.values_at(*mine.sort)
      end

      private

      def costs(groups, tests, log)
        estimates = Estimates.new(log, groups)
        groups.zip(tests).map { |group, names| estimates.seconds(group, names.size) { names } }
      end

      # Longest first, each to the part that has the least so far.
      def divide(groups, costs)
        totals = Array.new(@count) { |number| [0.0, number] }
        parts = Array.new(@count) { [] }
        order = groups.each_index.sort_by { |index| [-costs[index], groups[index].name, groups[index].file] }
        order.each do |index|
          least = totals.min
          least[0] += costs[index]
          parts[least[1]] << index
        end
        parts
      end

      def digest(parts)
        require 'zlib'
        Zlib.crc32(parts.inspect).to_s(16)
      end
    end
  end
end
