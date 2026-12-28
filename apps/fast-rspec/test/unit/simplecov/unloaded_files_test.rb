# frozen_string_literal: true

require_relative 'support/project'

# What the report has of files that no test loads.
class SimpleCovUnloadedFilesTest < Minitest::Test
  include CoverageProject

  parallelize_me!

  KINDS_OF_BRANCHES = <<~RUBY
    def kinds(a = nil, b = nil)
      unless a then 1 else 2 end
      case a when 1 then b&.to_s when 2, 3 then b ? 4 : 5 end
      case [a]
      in [Integer => c] if c > 1 then c
      in _ then 0
      end
      return 6 if b && (a ? b : nil)
    ensure
      kinds(1) while a == 2
    end
  RUBY

  # One process loads a file, another only lists it. If they name its branches differently, the
  # merged report has each of them twice.
  def test_a_file_nothing_loads_has_the_branches_ruby_gives_a_loaded_one
    skip 'measures lines only' if RUBY_ENGINE == 'truffleruby'

    in_project('lib/kinds.rb' => KINDS_OF_BRANCHES) do |run|
      result = run.call(<<~RUBY)
        require 'simplecov/no_defaults'
        listed = SimpleCov::StaticCoverageExtractor.call(File.read('lib/kinds.rb'))['branches']
        Coverage.start(branches: true)
        require 'kinds'
        loaded = Coverage.result.fetch(File.expand_path('lib/kinds.rb'))[:branches]
        p loaded.size, loaded == listed
      RUBY

      assert_equal "8\ntrue\n", result.out, result.err
    end
  end

  KINDS_OF_METHODS = <<~RUBY
    class Outer; class Inner; def one; end; end; end
    module Outer::Other
      class << self
        def two(a,
                b) = 1
      end
      def self.three; end
    end
    x = 1
    def été = x
    __END__
    def none
  RUBY

  def test_a_file_nothing_loads_has_the_methods_ruby_gives_a_loaded_one
    skip 'measures lines only' if RUBY_ENGINE == 'truffleruby'

    in_project('lib/kinds.rb' => KINDS_OF_METHODS) do |run|
      result = run.call(<<~RUBY)
        require 'simplecov/no_defaults'
        file = File.expand_path('lib/kinds.rb')
        listed = SimpleCov::StaticCoverageExtractor.call(File.read(file, encoding: 'UTF-8'))
        Coverage.start(methods: true)
        load file
        loaded = SimpleCov::ResultAdapter.call(Coverage.result).fetch(file)
        p loaded['methods'].size, loaded['methods'].keys - listed['methods'].keys
      RUBY

      assert_equal "4\n[]\n", result.out, result.err
    end
  end

  KINDS_OF_LINES = <<~RUBY
    # frozen_string_literal: true

    LIST = [
      1
    ].freeze

    def lines(a,
              b: 1)
      if a
        b
      else
        [a, b]
          .map(&:to_s)
      end
    end

    x = 0
    x += 1 while x < 3
  RUBY

  # With other lines, a file would have another total once something loads it.
  def test_a_file_nothing_loads_has_the_lines_ruby_gives_a_loaded_one
    in_project('lib/kinds.rb' => KINDS_OF_LINES) do |run|
      result = run.call(<<~RUBY)
        require 'simplecov/no_defaults'
        file = File.expand_path('lib/kinds.rb')
        listed = SimpleCov::UnloadedFiles.simulate([file], ['lines']).fetch(file)['lines']
        Coverage.start(lines: true)
        load file
        loaded = Coverage.result.fetch(file)[:lines]
        p loaded.compact.size, loaded.map { |hits| hits && 0 } == listed
      RUBY

      assert_match(/\A\d+\ntrue\n\z/, result.out, result.err)
    end
  end

  # A `BEGIN` block runs before anything else, wherever it stands.
  def test_listing_the_branches_of_a_file_runs_none_of_it
    skip 'measures lines only' if RUBY_ENGINE == 'truffleruby'

    in_project do |run|
      result = run.call(<<~'RUBY')
        require 'simplecov/no_defaults'
        ["BEGIN { puts :ran }", "1; BEGIN { puts :ran }", ":BEGIN; def a = 1", "=begin\nBEGIN {\n=end\ndef a = 1"].each do |source|
          p SimpleCov::StaticCoverageExtractor.call(source)['methods'].size
        end
      RUBY

      assert_equal "0\n0\n1\n1\n", result.out, result.err
    end
  end
end
