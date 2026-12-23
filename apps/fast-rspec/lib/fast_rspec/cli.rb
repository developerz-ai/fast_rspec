# frozen_string_literal: true

require 'io/wait'
require 'rbconfig'

module FastRspec
  # `fast_rspec [-n WORKERS] [paths and framework flags]`: runs whichever suites the project has.
  # Everything after our own flags goes to the framework untouched.
  class CLI
    USAGE = <<~TEXT
      Usage: fast_rspec [-n WORKERS] [paths] [rspec or minitest options]
             fast_rspec doctor           what a run would use here, and what is left of the old stack
             fast_rspec timings [LOGS]   write .fast_rspec_timings, by which machines divide a suite

        -n, --workers N   worker count (1 = serial; default: every core)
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

      return Doctor.new(out: @out).run if @args == ['doctor'] && !File.exist?('doctor')
      return Runner::Timings.new(out: @out).update(@args.drop(1)) if @args.first == 'timings' && !File.exist?('timings')

      extract_workers
      problem = extract_partition
      problem ? bad_partition(problem) : run_suites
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

    private

    def run_suites
      suites = suites_to_run
      return usage_error if suites.empty?

      suites.size == 1 ? start(suites.first) : run_all(suites)
    end

    def print(text)
      @out.print(text)
      0
    end

    def usage_error
      warn "fast_rspec: no spec/ or test/ directory here and no paths given\n\n#{USAGE}"
      64
    end

    def bad_partition(problem)
      warn "fast_rspec: --partition: #{problem}"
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

    def extract_workers
      index = places_of_options.find { |place| workers?(@args[place], @args[place + 1]) }
      return unless index

      flag = @args.delete_at(index)
      ENV['FAST_RSPEC_WORKERS'] = flag[/\d+\z/] || @args.delete_at(index)
    end

    # Minitest's own `-n NAME` stays Minitest's: only a number makes it a worker count.
    def workers?(flag, value)
      flag.match?(/\A(-n|--workers=?)\d+\z/) || (WORKER_FLAGS.include?(flag) && value.to_s.match?(/\A\d+\z/))
    end

    # Returns what is wrong with it, if anything.
    def extract_partition
      index = places_of_options.find { |place| @args[place].match?(/\A--partition(=|\z)/) }
      return unless index

      flag = @args.delete_at(index)
      value = flag.include?('=') ? flag.split('=', 2).last : @args.delete_at(index)
      ENV[Runner::Partition::VARIABLE] = Runner::Partition.resolve(value.to_s) { |problem| return problem }
      nil
    end

    def default_suites
      [(:rspec if Detect.rspec?), (:minitest if Detect.minitest?)].compact
    end

    # For each argument, the framework whose path it is; nil for options and their values.
    def path_owners
      @args.each_with_index.map do |arg, index|
        next if index.positive? && VALUE_FLAGS.include?(@args[index - 1])
        next unless File.exist?(arg.sub(LOCATION, ''))

        spec?(arg) ? :rspec : :minitest
      end
    end

    def spec?(path) = path.include?('_spec.rb') || path.split(File::SEPARATOR).include?('spec')

    # In this process: another would have to load Ruby and the bundle once more, which takes longer than many a suite.
    def start(suite)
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
