# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

class SimpleCovCLITest < Minitest::Test
  include CoverageCommand

  def test_help_lists_what_is_there
    help = simplecov('help')

    assert_equal [0, ''], [help.status, help.err]
    assert_equal %w[coverage show report uncovered merge diff patch open clean help version],
                 help.out[/^Commands:\n(.*?)\n\n/m, 1].scan(/^  (\w+)/).flatten
    [[], %w[-h], %w[--help], %w[help uncovered]].each { |arguments| assert_equal help, simplecov(*arguments) }
  end

  def test_every_command_explains_itself
    assert_answer <<~TEXT, 'clean', '--help'
      Usage: simplecov clean [options]

      clean                     Remove the coverage report directory

      clean options:
        --dry-run                 Print what would be removed without deleting
        -q, --quiet               Suppress status lines
    TEXT
    SimpleCov::CLI::COMMANDS.each_key do |name|
      answer = simplecov(name, '-h')

      assert_equal [0, ''], [answer.status, answer.err]
      assert_includes answer.out, "\n#{name} options:\n"
    end
  end

  # Its lines have to fit the options that the commands take.
  def test_help_knows_every_option
    options = simplecov('help').out.scan(/^  (?:-\w, )?(--[\w-]+)/).flatten.uniq
    taken = Dir[File.expand_path('../../../lib/fast_rspec/batteries/simplecov/cli/*.rb', __dir__)].flat_map do |file|
      File.read(file, encoding: 'UTF-8').scan(/parser\.on\((?:'-\w', )?'(--[\w-]+)/).flatten
    end

    assert_equal (taken.uniq - ['--help']).sort, options.sort
  end

  def test_the_version_is_that_of_the_release_it_follows
    %w[version --version -v].each { |argument| assert_answer "simplecov #{SimpleCov::VERSION}\n", argument }
  end

  def test_an_unknown_command_is_answered_with_the_help
    answer = simplecov('nope')

    assert_equal [1, ''], [answer.status, answer.out]
    assert_equal %(simplecov: unknown command "nope"\n#{simplecov('help').out}), answer.err
  end

  def test_upstreams_other_commands_say_that_they_are_not_here
    %w[run status history badge tests affected ratchet dead-code serve watch completions].each do |name|
      assert_refused "simplecov #{name}: fast_rspec does not have this command, `simplecov help` lists those it has",
                     name, '--help'
    end
  end

  def test_a_wrong_option_is_one_line
    { %w[uncovered --bogus] => 'invalid option: --bogus', %w[uncovered --top x] => 'invalid argument: --top x',
      %w[merge --output] => 'missing argument: --output' }.each do |arguments, problem|
      assert_refused "simplecov #{arguments.first}: #{problem} (run `simplecov help` for usage)", *arguments
    end
  end

  READERS = [%w[report], %w[uncovered], %w[coverage a.rb], %w[show a.rb], %w[show --json], %w[patch]].freeze

  def test_a_report_that_is_not_there_or_cannot_be_read
    Dir.mktmpdir do |dir|
      READERS.each do |arguments|
        name = "simplecov #{arguments.first}"

        assert_refused "#{name}: #{dir}/x.json not found", *arguments, '--input', "#{dir}/x.json"
        assert_match(/\A#{name}: cannot read "#{dir}" \(.*\)\n\z/, simplecov(*arguments, '--input', dir).err)
      end
    end
  end

  def test_a_report_that_is_none
    { '[]' => 'top-level value must be an object', '{"coverage":[]}' => '"coverage" must be an object',
      "{\"coverage\":\"\xFF\"}" => 'input is not valid UTF-8' }.each do |content, problem|
      with_report do |path|
        File.write(path, content)

        assert_refused %(simplecov uncovered: input file "#{path}" isn't valid JSON (#{problem})),
                       'uncovered', '--input', path
      end
    end
  end

  def test_what_the_parser_says_of_broken_json_is_one_line
    with_report do |path|
      File.write(path, "{\n{")

      assert_match(/\Asimplecov report: input file "#{path}" isn't valid JSON \(.+\)\n\z/,
                   simplecov('report', '--input', path).err)
    end
  end
end
