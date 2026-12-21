# frozen_string_literal: true

require 'rbconfig'

module FastRspec
  # `fast_rspec [-n WORKERS] [paths and framework flags]`: runs whichever suites the project has.
  # Everything after our own flags goes to the framework untouched.
  class CLI
    USAGE = <<~TEXT
      Usage: fast_rspec [-n WORKERS] [paths] [rspec or minitest options]

        -n, --workers N   worker count (1 = serial; default: every core)
        -v, --version     print the version
        -h, --help        this text

      Without paths, runs spec/ with RSpec and test/ with Minitest, whichever exist.
      FAST_RSPEC_POOL=fork|thread picks the pool, FAST_RSPEC_DISABLE=vcr,webmock turns batteries
      off, FAST_RSPEC_DEBUG=1 says what was detected and configured.
    TEXT

    # `path:12`, `path:12:30` and RSpec's `path[1:2,1:3]`.
    LOCATION = /(:\d+)+\z|\[[\d:,]+\]\z/

    WORKER_FLAGS = %w[-n --workers].freeze

    def initialize(argv, out: $stdout)
      @args = argv.dup
      @out = out
    end

    def run
      return print(USAGE) if @args.intersect?(%w[-h --help])
      return print("fast_rspec #{VERSION}\n") if @args.intersect?(%w[-v --version])

      extract_workers
      suites = suites_to_run
      return usage_error if suites.empty?

      suites.size == 1 ? replace_process(suites.first) : run_all(suites)
    end

    # [framework, arguments] pairs, RSpec first.
    def suites_to_run
      paths, options = @args.partition { |arg| File.exist?(arg.sub(LOCATION, '')) }
      return default_suites.map { |name| [name, options] } if paths.empty?

      specs, tests = paths.partition { |path| spec?(path) }
      { rspec: specs, minitest: tests }.reject { |_, list| list.empty? }.map { |name, list| [name, options + list] }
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

    # Minitest's own `-n NAME` stays Minitest's: only a number makes it a worker count.
    def extract_workers
      index = @args.index { |arg| arg.match?(/\A(-n|--workers=?)\d+\z/) } ||
              @args.each_cons(2).find_index { |flag, value| WORKER_FLAGS.include?(flag) && value.match?(/\A\d+\z/) }
      return unless index

      flag = @args.delete_at(index)
      ENV['FAST_RSPEC_WORKERS'] = flag[/\d+\z/] || @args.delete_at(index)
    end

    def default_suites
      [(:rspec if Detect.rspec?), (:minitest if Detect.minitest?)].compact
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
