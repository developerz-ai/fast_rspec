# frozen_string_literal: true

require 'rbconfig'

module FastRspec
  # `fast_rspec [-n WORKERS] [paths and framework flags]`: runs whichever suites the project has.
  # Everything after our own flags goes to the framework untouched.
  class CLI
    USAGE = <<~TEXT
      Usage: fast_rspec [-n WORKERS] [paths] [rspec or minitest options]
             fast_rspec doctor   what a run would use here, and what is left of the old stack

        -n, --workers N   worker count (1 = serial; default: every core)
        --partition I/N   run only part I of N, for a suite that N machines share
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

    def initialize(argv, out: $stdout)
      @args = argv.dup
      @out = out
    end

    def run
      return print(USAGE) if @args.intersect?(%w[-h --help])
      return print("fast_rspec #{VERSION}\n") if @args.intersect?(%w[-v --version])

      return Doctor.new(out: @out).run if @args == ['doctor'] && !File.exist?('doctor')

      extract_workers
      return bad_partition unless extract_partition

      suites = suites_to_run
      return usage_error if suites.empty?

      suites.size == 1 ? replace_process(suites.first) : run_all(suites)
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

    def print(text)
      @out.print(text)
      0
    end

    def usage_error
      warn "fast_rspec: no spec/ or test/ directory here and no paths given\n\n#{USAGE}"
      64
    end

    def bad_partition
      warn "fast_rspec: --partition takes a part such as 2/5\n\n#{USAGE}"
      64
    end

    # Minitest's own `-n NAME` stays Minitest's: only a number makes it a worker count.
    def extract_workers
      index = @args.index { |arg| arg.match?(/\A(-n|--workers=?)\d+\z/) } ||
              @args.each_cons(2).find_index { |flag, value| WORKER_FLAGS.include?(flag) && value.match?(/\A\d+\z/) }
      return unless index

      flag = @args.delete_at(index)
      ENV['FAST_RSPEC_WORKERS'] = flag[/\d+\z/] || @args.delete_at(index)
    end

    # Returns false if what is given is no part of anything.
    def extract_partition
      end_options = @args.index('--') || @args.length
      index = (0...end_options).find do |i|
        (i.zero? || !VALUE_FLAGS.include?(@args[i - 1])) && @args[i].match?(/\A--partition(=|\z)/)
      end
      return true unless index

      flag = @args.delete_at(index)
      value = flag.include?('=') ? flag.split('=', 2).last : @args.delete_at(index)
      ENV[Runner::Partition::VARIABLE] = value
      Runner::Partition.valid?(value.to_s)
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

    def replace_process(suite) = exec(*command(suite))

    # Each framework owns its process state and exit code, so two suites are two processes.
    def run_all(suites)
      suites.map { |suite| system(*command(suite)) }.all? ? 0 : 1
    end

    def command((framework, args))
      return [RbConfig.ruby, script('rspec'), *args] if framework == :rspec
      return [RbConfig.ruby, 'bin/rails', 'test', *args] if File.exist?('bin/rails')

      [RbConfig.ruby, '-Ilib', '-Itest', script('minitest'), *args]
    end

    def script(name) = File.expand_path("../../exe/#{name}", __dir__)
  end
end
