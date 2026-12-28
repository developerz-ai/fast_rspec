# frozen_string_literal: true

module FastRspec
  module Runner
    class Report
      # What a Suite's figures mean, and what can be done, in words that are the same for a terminal and a web page.
      module Phrases
        # What to do about a group that passed only when it ran again, by the cause.
        ADVICE = {
          'port' => 'Give it a port of its own: with 0 the system picks a free one',
          'file' => 'Give it a directory of its own, as from Dir.mktmpdir',
          'time' => 'Its time limit is too short for a machine with every core busy',
          'chance' => 'It failed with nothing beside it, too. Look for random data, the clock, rows without an ORDER ' \
                      'BY, and what the groups before it leave in the process',
          'shared' => 'It shares a file, a port, a service or other state with tests that run at the same time, or ' \
                      'fails by chance'
        }.freeze

        # What keeps the tests of a group together, by the framework.
        TOGETHER = {
          'rspec' => 'for a before(:context), an after(:context) or a fixed order',
          'minitest' => "for a fixed order, or as they are under 50 without `parallelize_me!` or Rails' `parallelize`"
        }.freeze

        module_function

        def headline(suite)
          run = suite.fetch(:next_run)
          process = run[:workers] == 1 ? 'in one process' : "on #{run[:workers]} workers"
          "#{title(suite)}: #{count(suite[:tests], 'test')} in #{count(suite[:groups], 'group')}, " \
            "#{seconds(suite[:seconds])} of work. Once the app has loaded, the next run takes about " \
            "#{seconds(run[:seconds])} #{process}#{with_more(run)}.#{at_worst(run[:at_worst])}"
        end

        # Where more workers would help.
        def with_more(run)
          more = run[:limits].find { |limit| limit[:kind] == 'work' }
          ", #{seconds(run[:seconds] - more[:saves])} on #{more[:workers]}" if more
        end

        def at_worst(worst)
          return unless worst

          " Or #{seconds(worst[:seconds])} if those of #{place(worst)} have to stay together: no run has tried yet."
        end

        def title(suite) = { 'rspec' => 'RSpec', 'minitest' => 'Minitest' }.fetch(suite.fetch(:framework))

        # Where the test is, and its name. A group has no line, and may be called after its file. Nil if it is no test.
        def failure(test)
          return unless test[:name]

          [test.values_at(:file, :line).compact.join(':'), test[:name]].uniq.join('  ')
        end

        def clash(clash)
          known = [", #{often(clash)}: #{clash[:failure]}", ADVICE.fetch(clash[:cause])] if clash[:cause]
          "#{place(clash)}#{known&.join('. ')}. Runs alone for #{count(clash[:runs_apart], 'more run')}."
        end

        # What holds up the next run, other than all of the work.
        def limits(suite)
          run = suite.fetch(:next_run)
          limits = run[:limits].reject { |limit| limit[:kind] == 'work' }
          limits.map do |limit|
            next no_workers(limit, run) if run[:workers] == 1 && limit[:kind] == 'start'

            limit(limit, run[:seconds], suite[:framework])
          end
        end

        def no_workers(limit, run)
          "The start of the workers took #{seconds(run[:start])} the last time. So the next run does without, but " \
            "with workers that are ready at once it takes about #{seconds(run[:seconds] - limit[:saves])}."
        end

        def limit(limit, whole, framework)
          part = "#{seconds(limit[:seconds])} of these #{seconds(whole)}"
          gain = "the run takes about #{seconds(whole - limit[:saves])}."
          case limit.fetch(:kind)
          when 'group' then "#{place(limit)} takes #{part} on any number of workers. #{count(limit[:tests], 'test')} " \
                            "in it stay together, #{TOGETHER.fetch(framework)}. Split it, and #{gain}"
          when 'test' then "#{place(limit)}, a single test, takes #{part} on any number of workers. Without it #{gain}"
          when 'apart' then "#{count(limit[:groups], 'group')} that clashed before, alone and after all others: " \
                            "#{seconds(limit[:seconds])}. Without that #{gain}"
          when 'start' then "Each worker needs #{part} until its first test is done, for a database, before(:suite), " \
                            "parallelize_setup or code that loads late. Without that #{gain}"
          end
        end

        def slow(slow)
          tests = ", #{count(slow[:tests], 'test')}" if slow[:tests] > 1
          "#{seconds(slow[:saves])} of #{seconds(slow[:seconds])}  #{place(slow)}#{tests}"
        end

        # Where a name does not say it, the file as well.
        def place(item) = item[:name].start_with?(item[:file]) ? item[:name] : "#{item[:name]} in #{item[:file]}"

        def seconds(number)
          return format('%.1f min', number / 60) if number >= 120
          return "#{number.round} s" if number >= 9.95

          format(number >= 0.95 ? '%.1f s' : '%.2f s', number)
        end

        def count(number, what) = "#{number} #{what}#{'s' unless number == 1}"

        def often(clash)
          beside, apart = clash.values_at(:beside, :apart)
          total = beside + apart
          "#{total == 1 ? 'once' : "#{total} times"}#{", #{apart} of them with nothing beside it" if apart.positive?}"
        end
      end
    end
  end
end
