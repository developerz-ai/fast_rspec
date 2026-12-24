# frozen_string_literal: true

module FastRspec
  module Impact
    # Which classes of a Minitest suite have to run. That cannot be told by the files: a class may be spread over
    # several of them, or have its tests from another one, and is filed under a single one. So all are loaded, as
    # always, and this stands in for a part of the suite. A class that is not surely one of those in the record is new.
    class Choice
      def initialize(record, selection, suite, log)
        @known = record.groups.select { |group| group.options == suite.options }
        @selection = selection
        @suite = suite
        @log = log
        @root = Dir.pwd
      end

      # See Runner::Partition for what these are for.
      def files = @selection.reasons.keys
      def log(_root) = @log
      def measured? = @log.saved?
      def divided? = false

      # Whole classes, each with nil for its tests. The block returns an item's Group and the names of its tests.
      def select(items, **, &)
        @present = items.map(&).to_h { |group, names| [key(group), digest(names)] }
        chosen = choose
        items.zip(@present.keys).filter_map { |item, key| [item, nil] if chosen.include?(key) }
      end

      # What tells the tests of a class now from others that it had, or nil if it is not there.
      def tests_of(file, name) = @present&.[]([file, name])

      # Whether the classes are known by now.
      def made? = !@present.nil?

      private

      def choose
        by_file, others = @present.keys.partition { |file, _name| @selection.reasons.key?(file) }
        others.select! { |key| new?(key) || affected?(key) }
        say_more(others.size) if others.any? && files.size < @suite.files.size
        (by_file + others).to_set
      end

      def say_more(count)
        more = count == 1 ? '1 more test class, which is' : "#{count} more test classes, which are"
        Runner.say("--changed: and #{more} affected as well, or not known by name and tests")
      end

      def key(group) = [File.expand_path(group.file, @root).delete_prefix("#{@root}/"), group.name]

      def digest(names) = Digest::SHA256.hexdigest(names.sort.join("\0"))[0, 16]

      def new?(key)
        return true if Runner::Partition::Names.address?(key.last) || recorded[key]&.tests != @present[key]

        family = family_of(key)
        present_families[family] != recorded_families[family]
      end

      # With one of them all that share its name.
      def affected?(key)
        recorded_families[family_of(key)].any? { |other| @selection.reason(recorded[other]) }
      end

      def family_of(key) = Runner::Partition::Names.family(key.last)

      # By file and name.
      def recorded
        @recorded ||= @known.reject { |group| group.name.empty? }.to_h { |group| [[group.file, group.name], group] }
      end

      def recorded_families = @recorded_families ||= families(recorded.keys)
      def present_families = @present_families ||= families(@present.keys)
      def families(keys) = keys.group_by { |key| family_of(key) }.transform_values(&:sort)
    end
  end
end
