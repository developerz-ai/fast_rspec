# frozen_string_literal: true

require 'io/wait'
require 'rbconfig'
require_relative 'environment'

module FastRspec
  # `fast_rspec [-n WORKERS] [paths and framework flags]`: runs whichever suites the project has.
  # Everything after our own flags goes to the framework untouched.
  class CLI
    autoload :Mistakes, 'fast_rspec/cli/mistakes'

    USAGE = <<~TEXT
      Usage: fast_rspec [-n WORKERS] [paths] [rspec or minitest options]
             fast_rspec doctor [--fix]   what a run would use here, and what is left of the old stack;
                                         --fix changes what is certain, from the Gemfile on
             fast_rspec timings [LOGS]   write .fast_rspec_timings, by which machines divide a suite
             fast_rspec report [-n N]    what earlier runs have taught: what failed, what clashes with other tests,
                                         what holds up the next run. `--json` for tools, `--github` for a CI step

        -n, --workers N   worker count (1 = serial; default: every core)
        --failed          run only the test classes and top-level groups that failed when they last ran
        --changed         run only the test files that a change since the last such run can affect.
                          The first one runs them all, to learn which files each of them needs
        --watch           stay, and run --changed whenever a file has been saved
        --partition I/N   run only part I of N, for a suite that N machines share; `auto` on CI
                          systems that number parallel jobs
        -v, --version     print the version
        -h, --help        this text

      Without paths, runs spec/ with RSpec and test/ with Minitest, whichever exist.
      FAST_RSPEC_POOL=fork|thread picks the pool, FAST_RSPEC_DISABLE=vcr,webmock turns batteries
      off, FAST_RSPEC_DEBUG=1 says what was detected and configured.
    TEXT

    # `path:12`, `path:12:30` and RSpec's `path[1:2,1:3]`.
    LOCATION = /(:\d+)+\z|\[[\d:,]+\]\z/

    WORKER_FLAGS = %w[-n --workers].freeze
    CHOICES = %w[--failed --changed --watch].freeze

    # RSpec's and Minitest's options whose value is the next argument: that is no path, even
    # when a file of that name exists.
    VALUE_FLAGS = %w[-I -r --require -O --options --order --seed --failure-exit-code --error-exit-code
                     --drb-port -f --format -o --out --deprecation-out --default-path -P --pattern
                     --exclude-pattern -e --example -E --example-matches -t --tag
                     -s -S --skip -n --name -i --include -x --exclude].freeze

    # Seconds that one process of a group may notice a signal later than another, on a busy machine.
    BYSTANDER_SECONDS = 1

    def initialize(argv, out: $stdout)
      @args = argv.dup
      @out = out
    end

    def run
      options = @args.values_at(*places_of_options)
      return print(USAGE) if options.intersect?(%w[-h --help])
      return print("fast_rspec #{VERSION}\n") if options.intersect?(%w[-v --version])

      return doctor if @args - ['--fix'] == ['doctor'] && !File.exist?('doctor')
      return Runner::Timings.new(out: @out).update(@args.drop(1)) if command?('timings')
      return report if command?('report')

      problem = extract_options
      problem ? bad_usage(problem) : run_tests
    end

    # [framework, arguments] pairs, RSpec first. Each gets the options and its own paths, in the
    # order given.
    def suites_to_run
      owners = path_owners
      named = %i[rspec minitest] & owners
      (named.empty? ? default_suites : named).map do |name|
        [name, @args.zip(owners).filter_map { |arg, owner| arg if owner.nil? || owner == name }]
      end
    end

    def self.spec?(path) = path.include?('_spec.rb') || path.split(File::SEPARATOR).include?('spec')

    private

    def run_tests
      suites = suites_to_run
      return usage_error if suites.empty?

      case @choice
      when '--failed' then run_failed(suites)
      when '--watch' then watch
      else run_suites(suites)
      end
    end

    def run_suites(suites) = suites.size == 1 ? start(suites.first) : run_all(suites)

    def run_failed(suites)
      failures = Runner::Partition::Failures.new
      suites = failures.narrow(suites.map { |suite| with_files(suite) })
      Runner.say("--failed: #{failures.summary}")
      return failures.unknown? ? 1 : 0 if suites.empty?

      ENV[Runner::Partition::VARIABLE] = Runner::Partition::FAILED
      run_suites(suites)
    end

    def watch
      require_relative 'watch'
      Watch.new(@args).start
    end

    def with_files((framework, args))
      owners = path_owners(args)
      Impact::Suite.new(framework, args, owners.each_index.select { |index| owners[index] })
    end

    def print(text)
      @out.print(text)
      0
    end

    def usage_error
      warn "fast_rspec: no spec/ or test/ directory here and no paths given\n\n#{USAGE}"
      64
    end

    def bad_usage(problem)
      warn "fast_rspec: #{problem}"
      64
    end

    # Where an option can be: at no place where another takes its value from, and before a `--`.
    def places_of_options
      places = []
      place = 0
      while place < @args.size && @args[place] != '--'
        places << place
        place += VALUE_FLAGS.include?(@args[place]) ? 2 : 1
      end
      places
    end

    def doctor
      Environment.new.review
      Doctor.start(fix: @args.size > 1, out: @out)
    end

    # Unless there is a file to run by that name.
    def command?(name) = @args.first == name && !File.exist?(name)

    # `-n` asks how long a run with so many workers would take.
    def report
      problem = extract_workers || Environment.new.review
      problem ? bad_usage(problem) : Runner::Report.new(out: @out).run(@args.drop(1))
    end

    # Our own. Returns what is wrong with the command line, if anything. The environment has its turn once it has what
    # the options say, and before there are two processes for two suites.
    def extract_options
      unknown_command || extract_workers || extract_partition || Environment.new.review || extract_choice
    end

    # A first argument is neither an option nor the value of one.
    def unknown_command
      word = @args.first
      Mistakes.command(word) if word&.match?(/\A[a-z]\w*\z/i) && !File.exist?(word)
    end

    # Returns what is wrong with it, if anything.
    def extract_workers
      index = places_of_options.find { |place| workers?(@args[place], @args[place + 1]) }
      return missing_number unless index

      flag = @args.delete_at(index)
      ENV['FAST_RSPEC_WORKERS'] = flag[/\d+\z/] || @args.delete_at(index)
      nil
    end

    # Minitest's own `-n NAME` stays Minitest's: only a number makes it a worker count.
    def workers?(flag, value)
      flag.match?(/\A(-n|--workers)=?\d+\z/) || (WORKER_FLAGS.include?(flag) && value.to_s.match?(/\A\d+\z/))
    end

    def missing_number
      place = places_of_options.find { |index| @args[index].match?(/\A(-n|--workers)(=|\z)/) }
      Mistakes.number(@args[place], @args[place + 1], suites_to_run.map(&:first)) if place
    end

    # Returns what is wrong with it, if anything.
    def extract_partition
      index = places_of_options.find { |place| @args[place].match?(/\A--partition(=|\z)/) }
      return unless index

      flag = @args.delete_at(index)
      value = flag.include?('=') ? flag.split('=', 2).last : @args.delete_at(index)
      ENV[Runner::Partition::VARIABLE] = Runner::Partition.resolve(value.to_s) do |problem|
        return "--partition: #{problem}"
      end
      nil
    end

    # The same for one of the CHOICES.
    def extract_choice
      places = places_of_options.select { |place| @args[place].start_with?(/(?:#{CHOICES.join('|')})(?:=|\z)/) }
      choices = @args.values_at(*places).uniq
      places.reverse_each { |place| @args.delete_at(place) }
      return "only one of #{CHOICES.join(', ')} at a time" if choices.size > 1
      return "#{choices.first}: this option takes no value" if choices.first&.include?('=')
      return unless (@choice = choices.first)

      require_relative 'impact'
      return "#{@choice} and a partition do not go together: #{TOGETHER}" if ENV.key?(Runner::Partition::VARIABLE)

      "#{@choice} #{Impact.obstacle}" if @choice != '--failed' && Impact.obstacle
    end

    TOGETHER = 'the machines would not agree on which tests there are to divide'
    private_constant :TOGETHER

    def default_suites
      [(:rspec if Detect.rspec?), (:minitest if Detect.minitest?)].compact
    end

    # For each argument, the framework whose path it is; nil for options and their values.
    def path_owners(args = @args)
      args.each_with_index.map do |arg, index|
        next if index.positive? && VALUE_FLAGS.include?(args[index - 1])
        next unless File.exist?(arg.sub(LOCATION, ''))

        self.class.spec?(arg) ? :rspec : :minitest
      end
    end

    # In this process: another would have to load Ruby and the bundle once more, which takes longer than many a suite.
    def start(suite)
      suite = affected_by_changes(suite) if @choice == '--changed'
      return 0 unless suite

      directories, script, args = command(suite)
      Upstream::CommandLine.given = [*directories.map { |directory| "-I#{directory}" }, script, *args]
      $LOAD_PATH.unshift(*directories.map { |directory| File.expand_path(directory) })
      ARGV.replace(args)
      script = File.expand_path(script)
      $PROGRAM_NAME = script # as `__FILE__` is there, for a script that compares them
      Process.setproctitle("ruby #{Upstream::CommandLine.given.join(' ')}")
      Batteries.start_coverage if ENV.key?('FAST_RSPEC_COVERAGE')
      load(script)
      0
    end

    # Nil if there is nothing to run.
    def affected_by_changes(suite)
      args = Impact::Session.new(with_files(suite)).prepare
      [suite.first, args] if args
    end

    # Each framework owns its process state and exit code, so two suites are two processes.
    def run_all(suites) = suites.map { |suite| run_apart(suite) }.all? ? 0 : 1

    # One that is told to end says what has run, and cleans up. The next one does not start.
    def run_apart(suite)
      running = early = ended_by = nil
      bystander = start_bystander
      previous = trap_both do |signal|
        ended_by = signal
        running ? pass_on(signal, running, bystander) : early = signal
      end
      running = launch(suite) do
        bystander.close
        trap('INT', previous['INT'])
        heed_first_sigterm
        signal_to(Process.pid, early) if early # the handler above got it, in this process or before the fork
      end
      signal_to(running, early) if early
      Process.wait2(running).last.success?
    ensure
      bystander&.close
      previous&.each { |signal, handler| trap(signal, handler) }
      end_by(ended_by) if ended_by
    end

    # The handlers there were before.
    def trap_both = %w[INT TERM].to_h { |signal| [signal, trap(signal) { yield signal }] }

    # Ctrl-C reaches the suite as well, and a second SIGINT would stop it at once. One that somebody has sent to this
    # process alone has to be passed on. Nothing tells the two apart but a process that only the first of them ends.
    def start_bystander
      IO.popen('cat', 'r+')
    rescue Errno::ENOENT
      File.open(File::NULL) # as if it had been hit: on Windows Ctrl-C reaches all processes of the console
    end

    # The bystander has nothing to say, so there is something to read only once it is gone.
    def pass_on(signal, suite, bystander)
      signal_to(suite, signal) unless signal == 'INT' && bystander.wait_readable(BYSTANDER_SECONDS)
    end

    def end_by(signal)
      exit 130 if signal == 'INT'
      raise SignalException, 'SIGTERM'
    end

    # Returns the process. The block is for one that has our signal handlers from the fork.
    def launch(suite)
      unless Process.respond_to?(:fork)
        directories, script, args = command(suite)
        return Process.spawn(RbConfig.ruby, *directories.map { |directory| "-I#{directory}" }, script, *args)
      end

      Process.fork do
        yield
        exit start(suite)
      end
    end

    def signal_to(suite, signal)
      Process.kill(signal, suite)
    rescue Errno::ESRCH
      nil # it has just ended
    end

    # Whoever signals the whole group, as `timeout` does, reaches the suite twice, as we pass it on. The second
    # would cut short what the first has begun.
    def heed_first_sigterm
      trap('TERM') do
        trap('TERM') { nil }
        raise SignalException, 'SIGTERM'
      end
    end

    # Directories for the load path, the program and its arguments.
    def command((framework, args))
      return [[], script('rspec'), args] if framework == :rspec
      return [[], 'bin/rails', ['test', *args]] if File.exist?('bin/rails')

      [%w[lib test], script('minitest'), args]
    end

    def script(name) = File.expand_path("../../exe/#{name}", __dir__)
  end
end
