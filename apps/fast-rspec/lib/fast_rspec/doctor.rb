# frozen_string_literal: true

module FastRspec
  # `fast_rspec doctor`: what a run would use here, and what is left of the stack fast_rspec
  # replaces. It only reads. The exit code says whether anything is left to do.
  class Doctor
    BUILT_IN = %w[
      rspec rspec-core rspec-expectations rspec-mocks rspec-support rspec-rails minitest minitest-mock
      webmock vcr faker factory_bot factory_bot_rails simplecov simplecov-html simplecov_json_formatter
      database_cleaner database_cleaner-core database_cleaner-active_record database_cleaner-mongo
      database_cleaner-mongoid database_cleaner-redis database_cleaner-sequel
    ].freeze
    # Ours behaves like the version of these that is in the bundle, so a line for one has work left
    # to do: without it another gem may bring in a newer one. The number is the newest major, which
    # ours behaves like if there is none.
    DECIDING = { 'minitest' => 6 }.freeze
    # Seeds, consoles and rake tasks use these too, where a gem of the test group is missing.
    APP_GEMS = %w[
      faker factory_bot factory_bot_rails database_cleaner database_cleaner-core database_cleaner-active_record
    ].freeze
    # They start a process per core, each of which would start workers of its own.
    PARALLEL_RUNNERS = %w[parallel_tests turbo_tests].freeze

    BINSTUBS = { 'rspec' => 'rspec-core', 'minitest' => 'minitest' }.freeze

    SUITES = { 'rspec' => 'spec/**/*_spec.rb', 'minitest' => 'test/**/{test_*,*_test}.rb' }.freeze

    # What starts a suite other than our rspec command, which puts ours first: Minitest's
    # own files, and what mentions one of these.
    TEST_HELPERS = '{,*/,*/*/}test/test_helper.rb'
    TEST_FILES = [TEST_HELPERS, SUITES['minitest']].freeze
    RSPEC_FILES = %w[Rakefile lib/tasks/**/*.rake spec/**/*_spec.rb].freeze
    # What can load a helper in spec/.
    SPEC_LOADERS = %w[.rspec{,-local} Rakefile lib/tasks/**/*.rake spec/**/*.rb].freeze
    RSPEC_AUTORUN = %r{^\s*require ['"]rspec/autorun['"]}
    RSPEC_TASK = %r{^\s*require ['"]rspec/core/rake_task['"]}
    # The task that loads Minitest ahead of the test files, unless its `test_prelude` says otherwise.
    MINITEST_TASK = /^(?!.*#).*\bMinitest::TestTask\b/
    # Upstream's process starts over with ours once something loads us.
    HANDED_OVER = %w[minitest rspec rspec-core].freeze

    COVERAGE_FILES = %w[.simplecov test/test_helper.rb spec/spec_helper.rb spec/rails_helper.rb].freeze
    COVERAGE_LOADERS = %w[.rspec Rakefile bin/* config/**/*.rb {features,spec,test}/**/*.rb].freeze

    # The last call decides for every class, also when it is made in a single one.
    PARALLELIZE = /^\s*parallelize\b/
    ONE_AT_A_TIME = /^\s*parallelize[ (]\s*workers:\s*[01]\b/

    # Upstream's framework hands over to ours as soon as a file does one of these.
    LOADS_OURS = %r{^\s*(?:require ['"]fast_rspec['"]|Bundler\.require\b|require.*config/environment)}
    REQUIRE = /^\s*(?:require|require_relative|load)[ (]\s*['"]([^'"]+)['"]/
    # What it loads is checked where it is defined.
    HELPER = %r{(?:\A|/)(?:test|spec|rails)_helper(?:\.rb)?\z}

    autoload :Bundle,      'fast_rspec/doctor/bundle'
    autoload :Commands,    'fast_rspec/doctor/commands'
    autoload :LostGems,    'fast_rspec/doctor/lost_gems'
    autoload :MinitestSix, 'fast_rspec/doctor/minitest_six'
    autoload :Tools,       'fast_rspec/doctor/tools'

    def initialize(root: Dir.pwd, bundle: Bundle.current, starts_over: Upstream::CommandLine.known?, out: $stdout)
      @root = root
      @bundle = bundle
      @starts_over = starts_over
      @commands = Commands.new(root)
      @out = out
    end

    def run
      todo = [*gems_to_change, coverage_threshold, coverage_never_started, *upstream_binstubs, upstream_command,
              *misled_files, minitest_task, *minitest_six, *parallel_commands, *parallel_setups].compact
      @out.puts(environment, '', *suites, *ci, *deciders, *kept_gems, *unused_gems, *tools.hints, '')
      @out.puts(todo.empty? ? 'Nothing left to do.' : ['To do:', *todo.map { |item| "  - #{item}" }])
      todo.empty? ? 0 : 1
    end

    private

    def environment
      config = FastRspec.configuration
      kind = config.pool == :fork ? 'forked processes' : 'threads'
      "fast_rspec #{VERSION} on #{RUBY_ENGINE} #{RUBY_ENGINE_VERSION}: #{workers(config)} (#{kind})"
    end

    def workers(config)
      return "#{config.workers} workers" unless config.workers == 1

      why = ', because TEST_ENV_NUMBER or PARALLEL_TEST_GROUPS is set' if config.divided? && !config.workers_forced?
      "1 worker#{why}"
    end

    def suites
      found = suite_files.map do |name, tests|
        directory = SUITES[name][%r{\A\w+/}]
        "  #{name.ljust(8)}  #{directory}, #{tests.size} #{tests.one? ? 'file' : 'files'}#{serial_note(name)}"
      end
      found.empty? ? ['  no *_spec.rb in spec/ and no *_test.rb in test/'] : found
    end

    def suite_files
      @suite_files ||= SUITES.transform_values { |pattern| files(pattern).grep_v(HELPER) }
                             .reject { |_, tests| tests.empty? }
    end

    # Rails leaves the choice to the suite, and so do we.
    def serial_note(name)
      return unless name == 'minitest' && rails?

      tests = files('test/**/*.rb')
      unless tests.any? { |file| read(file).match?(PARALLELIZE) }
        return ', one at a time: test_helper.rb does not call `parallelize`'
      end

      line = tests.filter_map { |file| place(file, ONE_AT_A_TIME) }.first
      ", one at a time: `parallelize(workers: 1)` in #{line} holds for the whole run, not for one class" if line
    end

    def ci = serial_ci + divided_ci

    def serial_ci
      return [] unless rails?

      @commands.one_worker.map { |line| "  #{line} sets PARALLEL_WORKERS to 1: Rails tests run one at a time there" }
    end

    # Nothing is wrong with it.
    def divided_ci
      @commands.dividers.uniq(&:last).map do |line, tool|
        "  #{line} divides the suite with #{tool}: `fast_rspec --partition` can do that, see #{Runner::Timings::GUIDE}"
      end
    end

    def rails? = File.exist?(path('bin/rails'))

    def gems_to_change
      [replaced_gems, *gems_of_the_app, *lost_gems, *required_deciders, *required_for_tools,
       *tools.missing(@bundle.without(replaced))]
    end

    # A gem that builds on RSpec brings it along.
    def unused_gems
      left = @bundle.without(replaced)
      brought = (left.needs.keys & BUILT_IN) - left.named
      { 'not used' => brought - left.ahead,
        'found before ours until something loads fast_rspec' => brought & left.ahead }.filter_map do |fate, gems|
        "  in the bundle for other gems' sake, #{fate}: #{gems.sort.join(', ')}" if gems.any?
      end
    end

    def replaced = (@bundle.named & (BUILT_IN + PARALLEL_RUNNERS)) - @bundle.deciding - of_the_app - tools.wanted.keys

    def tools
      @tools ||= Tools.new(@bundle, suites: suite_files.keys, rails: rails?, editor: File.directory?(path('.vscode')))
    end

    # Where the project may use upstream's gem without having ours.
    def of_the_app = @bundle.elsewhere.keys & @bundle.named & APP_GEMS

    def kept_gems
      groups = (of_the_app & @bundle.unrequired).to_h { |gem| [gem, "the group #{@bundle.elsewhere[gem].join(', ')}"] }
      { **groups, **tools.wanted.slice(*(@bundle.unrequired - @bundle.deciding)) }.map do |gem, user|
        "  gem '#{gem}' stays for #{user}: tests use ours"
      end
    end

    def required_for_tools
      lines = @bundle.named - @bundle.unrequired - @bundle.deciding
      tools.wanted.slice(*lines).map do |gem, tool|
        "add `require: false` to the line with gem '#{gem}'. Do not remove it: #{tool} looks for it"
      end
    end

    def gems_of_the_app
      (of_the_app - @bundle.unrequired).map do |gem|
        "#{gem} is in the group #{@bundle.elsewhere[gem].join(', ')}, which fast_rspec is not in. If something other " \
          'than tests uses it there, seeds for example, keep the line, add `require: false` to it and require ' \
          "'#{Upstream.feature(gem)}' where it is used. If not: bundle remove #{gem}"
      end
    end

    def replaced_gems
      return if replaced.empty?

      "these gems are built in, take them out of the Gemfile or gemspec: bundle remove #{replaced.sort.join(' ')}"
    end

    def deciders
      @bundle.deciding.map do |gem|
        "  gem '#{gem}' stays: ours behaves like the version it asks for, #{@bundle.versions[gem]}"
      end
    end

    def required_deciders
      (@bundle.deciding - @bundle.unrequired).map do |gem|
        "add `require: false` to the line with gem '#{gem}'. Do not remove it: it decides that ours behaves like " \
          "#{gem} #{@bundle.major(gem)}"
      end
    end

    # Not to be made anew by Bundler, for the project may have added something to them.
    def upstream_binstubs
      BINSTUBS.filter_map do |name, gem|
        file = path("bin/#{name}")
        next unless File.file?(file) && starts?(gem, file)

        "bin/#{name} would start the upstream gem: write `fast_rspec` in place of `#{gem}` where it calls `bin_path`"
      end
    end

    # simplecov 0.x counts a file that nothing loaded by its lines alone, 1.x and ours by its code.
    def coverage_threshold
      return unless @bundle.named.include?('simplecov') && @bundle.major('simplecov')&.zero?

      files = files(COVERAGE_FILES).select { |file| read(file).match?(/^\s*(?:SimpleCov\.)?minimum_coverage\b/) }
      return if files.empty?

      'ours counts files that no test loads as simplecov 1.x does, not as 0.x: check `minimum_coverage` in ' \
        "#{some(files)} against the first report"
    end

    # They load whatever Bundler put first, and still do without the gems that are to be removed.
    def lost_gems
      sources = files('{app,config,features,lib,spec,test}/**/*.rb').to_h { |file| [file, read(file)] }
      LostGems.new(@bundle.without(replaced), sources).findings.map do |gem, origin, files, feature|
        line = "add `gem '#{gem}'` to the Gemfile"
        if feature
          "#{line} and `require '#{feature}'` to #{some(files)}: only #{origin} brought and loaded it"
        else
          "#{line}: #{some(files)} requires it, and only #{origin} brought it along"
        end
      end
    end

    # Upstream's gem reads .simplecov when Bundler.require loads it. Ours loads with the first mention.
    def coverage_never_started
      return unless files('.simplecov').any? { |file| read(file).match?(/^[^#\n]*\bstart\b/) }
      return if files(COVERAGE_LOADERS).any? { |file| read(file).match?(/^[^#\n]*simplecov/i) }

      helper = files(%w[spec/spec_helper.rb test/test_helper.rb]).join(' and ')
      lines = "`require 'simplecov'` the first line"
      lines = "`require 'fast_rspec'` and `require 'simplecov'` the first lines" if ahead?('simplecov')
      "make #{lines} of #{helper.empty? ? 'the test helper' : helper}: .simplecov starts the coverage, and nothing " \
        'loads it where Bundler.require did'
    end

    def misled_files
      bundle = @bundle.without(replaced)
      return [] if bundle.ahead.empty?

      starts = helper_loads_ours? ? RSPEC_AUTORUN : Regexp.union(RSPEC_AUTORUN, RSPEC_TASK)
      starters = files(TEST_FILES).uniq + files(RSPEC_FILES).select { |file| read(file).match?(starts) }
      misled = starters.group_by { |file| misled_by(bundle, file) }
      misled.except(nil).map do |gem, files|
        "make `require 'fast_rspec'` the first line of #{some(files)}, or upstream's #{gem} is loaded there, not ours"
      end
    end

    def misled_by(bundle, file)
      features = read(file).scan(REQUIRE).flatten
      gem = bundle.misled_by(features)
      gem unless @starts_over && HANDED_OVER.include?(gem) && (loads_ours?(file) || helped?(features))
    end

    def helped?(features)
      features.grep(HELPER).any? { |name| name.include?('test') ? test_helper_loads_ours? : helper_loads_ours? }
    end

    def minitest_task
      return if (@starts_over && files(TEST_FILES).any? { |file| loads_ours?(file) }) || !ahead?('minitest')

      tasks = files(%w[Rakefile lib/tasks/**/*.rake]).select do |file|
        read(file).match?(MINITEST_TASK) && !read(file).include?('test_prelude')
      end
      "add #{Upstream::PRELUDE} in #{tasks.join(', ')}, or upstream's minitest is loaded there, not ours" if tasks.any?
    end

    def upstream_command
      command = @bundle.rspec_command
      return unless command && starts?('rspec-core', command) && files('spec/**/*_spec.rb').any?
      return if File.file?(path('bin/rspec')) || helper_loads_ours?

      "`bundle exec rspec` starts the upstream gem, and no helper in spec/ loads ours: make `require 'fast_rspec'` " \
        'the first line of spec/spec_helper.rb, or use `bundle exec fast_rspec`'
    end

    def ahead?(gem) = @bundle.without(replaced).ahead.include?(gem)

    def helper_loads_ours? = files('spec/*.rb').any? { |file| loads_ours?(file) && loaded?(file) }

    # What no other file mentions is a leftover.
    def loaded?(helper)
      return true if helper.match?(HELPER)

      name = File.basename(helper, '.rb').b
      (files(SPEC_LOADERS) - [helper]).any? { |file| read(file).include?(name) }
    end

    def test_helper_loads_ours? = files(TEST_HELPERS).any? { |file| loads_ours?(file) }
    def loads_ours?(file) = read(file).match?(LOADS_OURS)

    def minitest_six
      MinitestSix.new(@bundle, files('{test,spec}/**/*.rb').to_h { |file| [file, read(file)] }).findings
    end

    def parallel_commands
      @commands.parallel_runners.map do |line, command|
        "#{line} calls #{command}: rspec, minitest and rails test run on every core themselves"
      end
    end

    # Without the gem the task is gone, and with it the database that the workers' are made from.
    def parallel_setups
      @commands.parallel_setups.map do |line, task, once|
        "#{line} calls #{task} of parallel_tests: call #{once} instead, with RAILS_ENV=test. Each worker gets a " \
          'database of its own, made from that one'
      end
    end

    # RubyGems and Bundler write these scripts: `load Gem.bin_path("rspec-core", "rspec")`.
    def starts?(gem, script) = File.read(script, encoding: 'BINARY').match?(/bin_path\(["']#{gem}["']/)

    def files(patterns) = Dir.glob(patterns, base: @root).select { |name| File.file?(path(name)) }.sort
    def path(file) = File.join(@root, file)

    # "test/a_test.rb:3"
    def place(file, pattern)
      index = read(file).lines.index { |line| line.match?(pattern) }
      "#{file}:#{index + 1}" if index
    end

    def read(file) = File.read(path(file), encoding: 'BINARY')

    def some(files) = files.size > 3 ? "#{files.first(2).join(', ')} and #{files.size - 2} more" : files.join(', ')
  end
end
