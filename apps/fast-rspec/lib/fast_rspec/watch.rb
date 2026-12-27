# frozen_string_literal: true

require_relative 'impact'
require_relative 'runner/termination'

module FastRspec
  # `fast_rspec --watch`: stays, and runs `fast_rspec --changed` whenever a file of the project has been saved. See
  # docs/changed.md.
  #
  # What there is to run, and why, is for that command to find out. It goes by the content of the files, so nothing is
  # lost or runs twice if we look too early, too late or too often.
  class Watch
    autoload :Files, 'fast_rspec/watch/files'
    autoload :Keys,  'fast_rspec/watch/keys'
    autoload :Run,   'fast_rspec/watch/run'

    # Seconds between two looks at the files, and once some have changed: git or an editor may not be done yet.
    PAUSE = 0.25
    QUIET = 0.1

    # A file that changes in so many runs in a row, each of which is there because of that, is written by the tests.
    CIRCLES = 10

    AFFECTED = '--changed'
    # By the key; nil is for a run without any such choice.
    CHOICES = { "\r" => AFFECTED, "\n" => AFFECTED, 'f' => '--failed', 'a' => nil }.freeze
    LEGEND = ', or a key: Enter to run now, f for what failed, a for all, q to quit'
    private_constant :AFFECTED, :CHOICES, :LEGEND

    # `args` is the command line without `--watch`.
    def initialize(args, input: $stdin)
      @args = args
      @input = input
      @bundle = bundle
      @repeated = {}
    end

    # Until somebody ends it. Returns the exit status.
    def start
      previous = trap('INT') { interrupted }
      # The runs are in the background, where a program that wants something from the terminal would wait for ever.
      %w[TTIN TTOU].each { |signal| trap(signal, 'IGNORE') }
      @keys = Keys.new(@input)
      learn
      want(AFFECTED)
      turn until @status
      @status
    ensure
      # As the first thing of all, see there. Nobody else ends the run.
      Runner::Termination.held_back do
        @run&.stop
        @keys&.close
        trap('INT', previous || 'DEFAULT')
      end
    end

    private

    def turn
      press(@keys.wait(@wanted ? QUIET : PAUSE))
      return if @status

      changed = notice(@files.changed)
      conclude if @run&.over?
      begin_run if @wanted && @run.nil? && !changed
    end

    # Keys are for the time between two runs.
    def press(key)
      return if key.nil? || @run
      return @status = 0 if key == 'q'

      want(CHOICES[key]) if CHOICES.key?(key)
    end

    # A run in progress is told, and the watch goes on. The second Ctrl-C has it stop at once.
    def interrupted
      return @status = 130 unless @run

      @wanted = nil
      @run.interrupt
    end

    # Whether there are any that count. What is under way then has seen the files as they were, so it makes room for a
    # new run. The tests that have passed by then need not run again, unless the change affects them.
    def notice(names)
      names -= @written
      names -= Impact::Outputs.among(names, @records, Dir.pwd) if @run
      return false if names.empty? || (@run && in_circles?(names))

      want(AFFECTED)
      return true unless @run&.stop_soon

      Runner.interject("--watch: #{names.first(3).join(', ')}#{', …' if names.size > 3} changed, which comes first")
      true
    end

    def in_circles?(names)
      return false if @run.stopping?

      @repeated = names.to_h { |name| [name, @repeated.fetch(name, 0) + 1] }
      return false if @repeated.each_value.max < CIRCLES

      @written |= names # for this run
      Runner.interject("--watch: #{names.join(', ')} changed in each of the last #{CIRCLES} runs, as if the tests " \
                       'wrote it. So this run goes on, and none follows it. A line in .gitignore settles that')
      true
    end

    def want(choice)
      @wanted = [*choice, *@args]
    end

    def begin_run
      @run = Run.new(@wanted, fresh: bundle != @bundle)
      @wanted = nil
    end

    # What this process has been started with.
    def bundle
      gemfile = ENV.fetch('BUNDLE_GEMFILE', nil)
      [gemfile, "#{gemfile}.lock"].map { |path| File.binread(path) if path && File.file?(path) }
    end

    def conclude
      outcome = @run.outcome
      @run = nil
      learn
      return if @wanted

      @repeated = {}
      Runner.say("--watch: #{outcome}, waiting for a change#{LEGEND if @keys.any?}")
    end

    # What the runs have found out by now: which files they write themselves, and which they need from elsewhere.
    def learn
      @records = Impact::Record::FRAMEWORKS.map { |name| Impact::Record.load(Impact::Record.path(name)) }
      @written = @records.flat_map(&:outputs)
      tree = Impact::Tree.of_project(@records.flat_map { |record| record.files.keys })
      return if @files&.of?(tree)

      @files = Files.new(tree)
      # The runs are copies of this process, so they need neither read every file nor load the parser.
      Impact::Snapshot.new(tree).remember
      require 'prism'
    end
  end
end
