# frozen_string_literal: true

module Minitest
  # Finds the loaded tests at given lines.
  class TestLocations
    Location = Struct.new(:klass, :name, :path, :lines) do
      def at?(wanted)
        return lines.cover?(wanted) unless wanted.is_a?(Range)

        first, last = wanted.minmax
        !first.nil? && first <= lines.end && last >= lines.begin # `9-5` is no line
      end

      def to_s = "#{path}:#{lines.begin}-#{lines.end}"
    end

    # +by_line+: { file => [line or range of lines] }
    def initialize(by_line)
      @by_line = by_line
      @sources = {}
    end

    # The source of a regexp that matches the selected tests: those at a line asked for, and all
    # tests of files named without lines.
    def pattern
      groups = selected.group_by(&:klass).map do |klass, tests|
        names = tests.map { |test| Regexp.escape(test.name) }
        "#{Regexp.escape(klass.name)}##{names.one? ? names.first : "(?:#{names.join('|')})"}"
      end
      groups.join('|')
    end

    # Prints the lines without a test and the nearest ones that have one. False if there are none.
    def report_missing
      missing = @by_line.flat_map { |file, lines| lines.map { |line| [file, line] } }
                        .reject { |file, line| selected.any? { |test| test.path == file && test.at?(line) } }
      return false if missing.empty?

      puts '', 'ERROR: test(s) not found at:'
      missing.each { |file, line| suggest(file, line) }
      [$stdout, $stderr].each(&:flush)
      true
    end

    private

    def suggest(file, line)
      puts "  #{file}:#{line}", '', 'Did you mean?', ''
      line = line.begin if line.is_a?(Range)
      nearest = all.select { |test| test.path == file }.min_by(2) { |test| (test.lines.begin - line).abs }
      nearest.each do |test|
        puts format('  %-30<place>s (dist=%+<distance>d) (%<name>s)',
                    place: test, distance: test.lines.begin - line, name: test.name)
      end
      puts
    end

    def selected
      @selected ||= all.select do |test|
        lines = @by_line[test.path]
        lines.nil? || lines.any? { |line| test.at?(line) }
      end
    end

    def all
      @all ||= begin
        Minitest.seed ||= 42 # runnable_methods shuffles
        Runnable.runnables.flat_map do |klass|
          tests = klass.runnable_methods.map { |name| locate(klass, name) }
          tests.sort_by { |test| [test.path, test.lines.begin, test.name] }
        end
      end
    end

    def locate(klass, name)
      path, first = klass.instance_method(name).source_location
      Location.new(klass, name, path.delete_prefix("#{Dir.pwd}/"), first..last_line(path, first))
    end

    # The definition ends where its lines first parse on their own.
    def last_line(path, first)
      require 'ripper'

      source = +''
      lines = @sources[path] ||= File.readlines(path, encoding: Encoding::UTF_8)
      length = lines.drop(first - 1).find_index do |line|
        source << line
        !Ripper.new(source).tap(&:parse).error?
      end
      first + length.to_i
    end
  end
end
