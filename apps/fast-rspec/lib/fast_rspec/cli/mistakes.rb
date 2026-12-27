# frozen_string_literal: true

module FastRspec
  class CLI
    # What to say about a command line that would make a framework run nothing, or fail with a backtrace.
    module Mistakes
      # What people try, and what it is called here.
      COMMANDS = {
        'doctor' => 'doctor', 'timings' => 'timings', 'report' => 'report', 'help' => '--help', 'version' => '--version'
      }.freeze

      # For Minitest's -n, even if there is a file by that name: `/tmp/` is a pattern and a directory.
      TEST_NAME = %r{\Atest_|#|\A/.*/\w*\z}

      class << self
        # About a first argument that names no file.
        def command(word)
          return '`fast_rspec doctor` takes no other argument than --fix' if word == 'doctor'

          similar = COMMANDS[word] || COMMANDS[spelt_like(word)]
          "there is no file and no command #{word}. " +
            (similar ? "Did you mean `fast_rspec #{similar}`?" : '`fast_rspec --help` lists them.')
        end

        # About `-n` or `--workers` without a number, or nil if it is Minitest's own `-n NAME`. RSpec's -n, in full
        # --next-failure, takes nothing. It runs no example and passes where none has failed before: not what somebody
        # wants who has left out the number, whatever stands in its place.
        def number(flag, value, frameworks)
          value = flag.delete_prefix('-n=') if flag.start_with?('-n=')
          name = flag.start_with?('-n') && test_name?(value)
          return if name && frameworks == [:minitest]

          problem = "#{flag[/[^=]+/]} takes a number of workers, as in `fast_rspec -n 4`"
          return problem unless flag.start_with?('-n') && frameworks.include?(:rspec)

          problem += ". RSpec's own -n is --next-failure here"
          return problem unless name && frameworks.include?(:minitest)

          "#{problem}, and Minitest's goes with its paths, as in `fast_rspec -n #{value} test`"
        end

        private

        def test_name?(value)
          return false if value.nil? || value.start_with?('-')

          TEST_NAME.match?(value) || !File.exist?(value.sub(LOCATION, ''))
        end

        def spelt_like(word)
          require 'did_you_mean'
          DidYouMean::SpellChecker.new(dictionary: COMMANDS.keys).correct(word).first
        rescue LoadError
          nil # not every Ruby has it
        end
      end
    end
  end
end
