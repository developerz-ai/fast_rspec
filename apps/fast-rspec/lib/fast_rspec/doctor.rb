# frozen_string_literal: true

module FastRspec
  # `fast_rspec doctor`: what a run would use here, and what is left of the stack fast_rspec
  # replaces. It only reads, unless told to `--fix` what is certain. The exit code says whether
  # anything is left to do.
  class Doctor
    BUILT_IN = Upstream::REBUILT.flatten.freeze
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
    REPLACED = [*BUILT_IN, *PARALLEL_RUNNERS].freeze

    BINSTUBS = { 'rspec' => 'rspec-core', 'minitest' => 'minitest', 'simplecov' => 'simplecov' }.freeze

    HELPERS = %w[spec/{spec_helper,helper,minitest_helper}.rb test/{test_helper,helper,minitest_helper}.rb].freeze
    COVERAGE_FILES = %w[.simplecov test/test_helper.rb spec/spec_helper.rb spec/rails_helper.rb].freeze

    REQUIRE = /^\s*(?:require|require_relative|load)[ (]\s*['"]([^'"]+)['"]/
    # What it loads is checked where it is defined.
    HELPER = %r{(?:\A|/)(?:(?:minitest|rails|spec|test)_)?helper(?:\.rb)?\z}

    autoload :Bundle,      'fast_rspec/doctor/bundle'
    autoload :Commands,    'fast_rspec/doctor/commands'
    autoload :FirstLines,  'fast_rspec/doctor/first_lines'
    autoload :Fix,         'fast_rspec/doctor/fix'
    autoload :GemChanges,  'fast_rspec/doctor/gem_changes'
    autoload :GemEditor,   'fast_rspec/doctor/gem_editor'
    autoload :Gemfile,     'fast_rspec/doctor/gemfile'
    autoload :GemLines,    'fast_rspec/doctor/gem_lines'
    autoload :Gemspec,     'fast_rspec/doctor/gemspec'
    autoload :LoadOrder,   'fast_rspec/doctor/load_order'
    autoload :Log,         'fast_rspec/doctor/log'
    autoload :LostGems,    'fast_rspec/doctor/lost_gems'
    autoload :Manifest,    'fast_rspec/doctor/manifest'
    autoload :Manifests,   'fast_rspec/doctor/manifests'
    autoload :MinitestSix, 'fast_rspec/doctor/minitest_six'
    autoload :Orphans,     'fast_rspec/doctor/orphans'
    autoload :Overview,    'fast_rspec/doctor/overview'
    autoload :Project,     'fast_rspec/doctor/project'
    autoload :Repository,  'fast_rspec/doctor/repository'
    autoload :Source,      'fast_rspec/doctor/source'
    autoload :Stays,       'fast_rspec/doctor/stays'
    autoload :Suites,      'fast_rspec/doctor/suites'
    autoload :Tools,       'fast_rspec/doctor/tools'

    def initialize(root: Dir.pwd, bundle: Bundle.current, starts_over: Upstream::CommandLine.known?, out: $stdout)
      @project = Project.new(root)
      @bundle = bundle
      @starts_over = starts_over
      @commands = Commands.new(root)
      @out = out
    end

    def self.start(fix:, out:) = (fix ? Fix : self).new(out: out).run

    # `also` has what is left to do besides, from before a change that hides it for example.
    def run(also: [])
      todo = also | things_to_do
      overview = Overview.new(@project, suite_files, @commands)
      @out.puts(*overview.lines, *deciders, *kept_gems, *unused_gems, *two_commands, *second_start, *tools.hints, '')
      @out.puts(todo.empty? ? overview.next_step : ['To do:', *todo.map { |item| "  - #{item}" }])
      todo.empty? ? 0 : 1
    end

    def replaced = (@bundle.named & REPLACED) - @bundle.deciding - of_the_app - tools.wanted.keys

    # The bundle once the replaced gems are gone.
    def left = @left ||= @bundle.without(replaced)

    # The gems of lines that have to stay, but not to load upstream's.
    def to_unrequire = (@bundle.deciding | (tools.wanted.keys & @bundle.named)) - @bundle.unrequired

    # Gems that Datadog CI looks for.
    def absent_for_tools = tools.absent(left)

    # They load whatever Bundler put first, and still do without the gems that are to be removed. Generators run in a
    # Rails app, which has what they need.
    def lost_gems
      sources = files('{app,config,features,lib,spec,test}/**/*.rb').grep_v(%r{\Alib/(?:rails/)?generators/})
      sources = sources.to_h { |file| [file, read(file)] }
      LostGems.new(left, sources).findings
    end

    def first_lines = @first_lines ||= FirstLines.new(@project, left, suite_files, starts_over: @starts_over)

    def orphans = Orphans.new(@project, @bundle, left).lines

    # By the name of the script, the upstream gem that it starts.
    def upstream_binstubs
      BINSTUBS.select do |name, gem|
        file = path("bin/#{name}")
        File.file?(file) && @project.starts?(gem, file)
      end
    end

    # Whether a run that upstream's `rspec` command starts may stay one of upstream's. Without rspec-core in the bundle
    # Bundler has that command run ours, whatever other projects have installed next to it.
    def never_handed_over?
      left.needs.key?('rspec-core') && suite_files.key?('rspec') && !File.file?(path('bin/rspec')) &&
        !first_lines.helper_loads_ours?
    end

    # simplecov 0.x counts a file that nothing loaded by its lines alone, 1.x and ours by its code.
    def coverage_threshold
      return unless @bundle.named.include?('simplecov') && @bundle.major('simplecov')&.zero?

      files = files(COVERAGE_FILES).select { |file| read(file).match?(/^[^#\n]*\bminimum_coverage\b/) }
      return if files.empty?

      'ours counts files that no test loads as simplecov 1.x does, not as 0.x: check `minimum_coverage` in ' \
        "#{some(files)} against the first report"
    end

    def suite_files = (@suites ||= Suites.new(@project)).to_h

    private

    def things_to_do
      [*gems_to_change, coverage_threshold, coverage_never_started, *binstubs_to_change, upstream_command,
       *misled_files, minitest_task, *minitest_six, *orphans_to_remove, *parallel_commands, *parallel_setups].compact
    end

    def gems_to_change
      [replaced_gems, *gems_of_the_app, *gems_to_name, *required_deciders, *required_for_tools, *gems_for_tools]
    end

    # A gem that builds on RSpec brings it along.
    def unused_gems
      brought = (left.needs.keys & BUILT_IN) - left.named
      { 'not used' => brought - left.ahead,
        'found before ours until something loads fast_rspec' => brought & left.ahead }.filter_map do |fate, gems|
        "  in the bundle for other gems' sake, #{fate}: #{gems.sort.join(', ')}" if gems.any?
      end
    end

    # With both in the bundle it says so at each start, whoever's script that goes through.
    def two_commands
      return [] unless left.needs.key?('rspec-core') && suite_files.key?('rspec')

      ['  Bundler remarks in three lines that there are two `rspec` commands, ours and rspec-core\'s. That does no ' \
       'harm, and `bundle exec fast_rspec` starts without']
    end

    def second_start
      files = first_lines.rspec_tasks_that_start_twice
      return [] if files.empty?

      ["  the task in #{some(files)} starts Ruby twice, as upstream's `rspec` hands over to ours. On JRuby that " \
       "takes seconds. With `require 'fast_rspec'` ahead of `require 'rspec/core/rake_task'` it starts once"]
    end

    def tools
      @tools ||= Tools.new(@bundle, suites: suite_files.keys, rails: @project.rails?,
                                    editor: File.directory?(path('.vscode')))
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
    def binstubs_to_change
      upstream_binstubs.map do |name, gem|
        "bin/#{name} would start the upstream gem: write `fast_rspec` in place of `#{gem}` where it calls `bin_path`"
      end
    end

    def gems_to_name
      lost_gems.map do |gem, origin, files, feature|
        line = "add `gem '#{gem}'` to the Gemfile"
        if feature
          "#{line} and `require '#{feature}'` to #{some(files)}: only #{origin} brought and loaded it"
        else
          "#{line}: #{some(files)} requires it, and only #{origin} brought it along"
        end
      end
    end

    def gems_for_tools
      absent_for_tools.map do |gem|
        "add `gem '#{gem}', require: false` to the Gemfile: Datadog CI looks for it, and records no test without"
      end
    end

    def coverage_never_started
      return unless first_lines.coverage_never_started?

      helper = first_lines.coverage_helpers.join(' and ')
      lines = first_lines.coverage_features.map { |feature| "`require '#{feature}'`" }.join(' and ')
      "make #{lines} the first #{lines.include?(' and ') ? 'lines' : 'line'} of " \
        "#{helper.empty? ? 'the test helper' : helper}: .simplecov starts the coverage, and nothing " \
        'loads it where Bundler.require did'
    end

    def misled_files
      first_lines.misled.map do |gem, files|
        "make `require 'fast_rspec'` the first line of #{some(files)}, or upstream's #{gem} is loaded there, not ours"
      end
    end

    def minitest_task
      tasks = first_lines.minitest_tasks
      "add #{Upstream::PRELUDE} in #{tasks.join(', ')}, or upstream's minitest is loaded there, not ours" if tasks.any?
    end

    def upstream_command
      command = @bundle.rspec_command
      return unless command && @project.starts?('rspec-core', command) && never_handed_over?

      "`bundle exec rspec` starts the upstream gem, and no helper in spec/ loads ours: make `require 'fast_rspec'` " \
        'the first line of spec/spec_helper.rb, or use `bundle exec fast_rspec`'
    end

    def minitest_six
      helper = files(HELPERS).max_by { |file| file.start_with?('test/') ? 1 : 0 } || 'test/test_helper.rb'
      MinitestSix.new(@bundle, files('{test,spec}/**/*.rb').to_h { |file| [file, read(file)] }, helper: helper).findings
    end

    def orphans_to_remove
      orphans.map do |line|
        "#{line} requires #{line.feature}, which goes with #{line.gem}: take that out too, or whatever loads the " \
          'file ends in a LoadError'
      end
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

    def files(patterns) = @project.files(patterns)
    def path(file) = @project.path(file)
    def read(file) = @project.read(file)
    def some(files) = @project.some(files)
  end
end
