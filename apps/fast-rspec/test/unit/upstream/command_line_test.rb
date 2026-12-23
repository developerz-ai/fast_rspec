# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/upstream/command_line'

# What can be started over of a line in which nothing separates the arguments.
class UpstreamCommandLineTest < Minitest::Test
  CommandLine = FastRspec::Upstream::CommandLine

  # What comes after an option that may have a name, attached or not, may belong to it.
  def test_which_titles_can_be_taken_apart
    parse = ->(words) { CommandLine.parse("ruby m #{words}", program: 'm', argv: []) }
    file = __FILE__
    whole = ["#{file}:12", "-v #{file} #{file}:3", "-l 4 #{file}", "--seed 7 --verbose #{file}", "--seed=7 #{file}",
             "-r #{__dir__}", "#{__dir__} #{file}"]
    unclear = ['--example=returns 404', '--name=adds 2', '-nadds 2', '--name=is -v', "--name=/a|b/ #{file}",
               "-n 2 #{file}", "-n #{file} -v", 'one two', "-l #{file} #{file}", 'missing_test.rb other_test.rb']

    assert_equal(whole.map { |words| ['m', *words.split] }, whole.map(&parse))
    assert_equal [nil], unclear.map(&parse).uniq
  end

  def test_the_options_for_ruby_are_told_from_their_values_in_what_ps_prints
    parse = lambda do |options|
      CommandLine.parse("ruby #{options} -fd", program: '/gems/rspec', argv: %w[-fd])
    end
    whole = { '-w -I lib -S rspec' => '-w -I lib -S /gems/rspec', '-wI lib -r set /gems/rspec' => nil,
              '-Ilib -I test/rspec /gems/rspec' => nil }
    # The process is in the directory behind -C by now.
    unclear = ['-I my lib /gems/rspec', '-I my lib -S rspec', '-C lib /gems/rspec', 'rspec']

    assert_equal(whole.map { |options, same| "#{same || options} -fd".split }, whole.keys.map(&parse))
    assert_equal [nil], unclear.map(&parse).uniq
  end
end
