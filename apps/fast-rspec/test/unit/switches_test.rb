# frozen_string_literal: true

require 'test_helper'
require 'optparse'

# Whatever it reads, it reads as OptionParser does.
class SwitchesTest < Minitest::Test
  WORDS = %w[
    file - -- 12 -5 -x -rlib -r --require --require=lib --require= -r=lib --req -s -s7 --seed --seed=012 --seed=7
    --seed=x -q -qv --quiet --quiet=1 --color --no-color --no-quiet --fail --fail=2 --no-fail -p -p3 --profile
    --profile=3 --no-profile --Quiet
  ].freeze

  # What the actions were called with, and the arguments that are left.
  def define(parser, seen)
    parser.banner = 'Usage'
    parser.on('-h', '--help', 'Prints the parser.') { seen << [:help, parser] }
    parser.on('-r', '--require PATH', 'Required.') { |value| seen << [:require, value] }
    parser.on('-s', '--seed SEED', Integer, 'A number.') { |value| seen << [:seed, value] }
    parser.separator('')
    parser.on('-q', '--quiet', 'None.') { |value| seen << [:quiet, value] }
    parser.on('--[no-]color', 'Either.') { |value| seen << [:color, value] }
    parser.on('--[no-]fail[=COUNT]', 'Optional.') { |value| seen << [:fail, value] }
    parser.on('-p', '--[no-]profile [COUNT]', 'Optional, and maybe the next one.') { |value| seen << [:profile, value] }
  end

  def quick(args)
    seen = []
    rest = FastRspec::Switches.new { |parser| define(parser, seen) }.read(args)
    [seen, rest]
  end

  def full(args)
    seen = []
    [seen, OptionParser.new { |parser| define(parser, seen) }.parse(args)]
  end

  def test_what_it_reads_is_what_option_parser_reads
    read = WORDS.product(WORDS, [nil, 'file', '-q']).map(&:compact).count do |args|
      seen, rest = quick(args)
      next unless rest

      assert_equal full(args), [seen, rest], args.join(' ')
      true
    end

    assert_operator read, :>, 1000
  end

  def test_the_rest_is_left_alone
    [%w[-h], %w[-q --help], %w[-qv], %w[--req lib], %w[--seed x], %w[-q --unknown], %w[-r],
     %w[--quiet=1]].each do |args|
      assert_equal [[], nil], quick(args), args.join(' ')
    end
  end

  def test_a_shell_that_wants_options_first_gets_option_parser
    before = ENV.fetch('POSIXLY_CORRECT', nil)
    ENV['POSIXLY_CORRECT'] = '1'

    assert_nil quick(%w[file -q]).last
  ensure
    ENV['POSIXLY_CORRECT'] = before
  end
end
