# frozen_string_literal: true

$LOAD_PATH.unshift 'test', 'lib', '.'

require 'simplecov' if ENV['MT_COV'] || ARGV.delete('--simplecov')
require_relative 'autorun'
require_relative 'path_expander'

module Minitest
  # The `minitest [paths] [options]` command.
  class Sprint
    def self.run(args = ARGV)
      if args.delete('--bisect') || args.delete('-b')
        require_relative 'bisect'
        return Bisect.run(args)
      end

      PathExpander.new(args).process { |file| require file }
    end

    # Lists commands that run the failed tests again, by name or by `file:line`.
    class SprintReporter < AbstractReporter
      attr_accessor :style, :results

      def initialize(style = :regexp)
        super()
        self.style = style
        self.results = []
      end

      def record(result)
        results << result unless result.passed? || result.skipped?
      end

      def report
        return if results.empty?

        puts '', 'Happy Happy Sprint List:', ''
        print_list
        puts
      end

      def print_list
        case style
        when :regexp then results.each { |result| puts "  minitest -n #{result.class_name}##{result.name}" }
        when :lines then print_lines
        else raise "unsupported style: #{style.inspect}"
        end
      end

      private

      def print_lines
        files = results.map(&:source_location).group_by { |path, _line| path.delete_prefix("#{Dir.pwd}/") }
        files.sort.each { |path, places| puts "  minitest #{path}:#{places.map(&:last).sort.join(',')}" }
      end
    end

    # The same as rake commands.
    class RakeReporter < SprintReporter
      attr_accessor :name

      def initialize(name = nil)
        super()
        self.name = name
      end

      def print_list
        results.each { |result| puts ['  rake', name, "N=#{result.class_name}##{result.name}"].compact.join(' ') }
      end
    end
  end
end
