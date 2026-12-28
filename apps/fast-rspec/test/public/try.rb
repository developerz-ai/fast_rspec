# frozen_string_literal: true

require 'etc'
require 'optparse'
require_relative 'copy'
require_relative 'project'
require_relative 'results'
require_relative 'timing'

module PublicSuites
  # One project: its suite on upstream's test stack, on ours with one worker, and on ours in parallel, with one seed.
  class Trial
    BASE = File.expand_path('../../../../tmp/try', __dir__)
    SHOWN = 20

    # What a run came to, for the table.
    Run = Struct.new(:title, :results, :seconds, :differences)

    def initialize(project, options, out: $stdout)
      @project = project
      @options = options
      @out = out
      @base = File.join(BASE, project.copies)
    end

    # Whether everything was the same.
    def call
      upstream = @options[:only] ? remembered : on('upstream') { |copy| [run(copy, 'upstream')] }.first
      runs = on('ours') { |copy| titles.map { |title| run(copy, title, against: upstream.results) } }
      summary(upstream, runs)
      runs.all? { |run| run.differences.empty? }
    end

    private

    def titles
      parallel = Array.new(@options[:runs]) { |index| "parallel #{index + 1}" }
      { 'serial' => ['serial'], 'parallel' => parallel }.fetch(@options[:only], ['serial', *parallel])
    end

    def on(stack)
      copy = Copy.new(@project, stack, @base)
      FileUtils.rm_rf(File.join(@base, stack)) if @options[:fresh]
      say "#{stack}: preparing" unless copy.prepared?
      copy.prepare
      copy.left_to_do.each { |line| say "doctor leaves to do: #{line}" } if stack == 'ours'
      copy.ready { yield copy }
    end

    def remembered
      results = read(File.join(@base, 'upstream', 'code'), recording('upstream'))
      Run.new('upstream', results, 0.0, [])
    rescue Errno::ENOENT
      raise Unusable, 'upstream has not run with this seed yet: leave out --only'
    end

    # Projects that share their copies have files of their own there.
    def file(title) = [(@project.name if @project.copies != @project.name), title.tr(' ', '-')].compact.join('-')

    def recording(title) = File.join(@base, "#{file(title)}-#{@options[:seed]}.json")

    def run(copy, title, against: nil)
      record = recording(title)
      FileUtils.rm_f([record, copy.log(file(title))])
      _, seconds, exit_status = copy.run(file(title), command(record), environment(title, record))
      results = read(copy.root, record, title: title, copy: copy, exit_status: exit_status)
      differences = against ? against.differences(results, known: @project.known) : []
      differences += copy.restore.map { |file| "#{file}: a file of the repository was changed" }
      say "#{title.ljust(11)} #{results.size} tests, #{results.failed.size} failed, #{seconds.round(1)} s" \
          "#{", #{differences.size} different" if differences.any?}"
      Run.new(title, results, seconds, differences)
    end

    def command(record)
      return @project.command unless @project.rspec?

      [*@project.command, '--seed', @options[:seed].to_s, '--format', 'progress', '--format', 'json', '--out', record]
    end

    def environment(title, record)
      workers = title == 'serial' ? 1 : @options[:workers]
      env = title == 'upstream' ? {} : { 'FAST_RSPEC_WORKERS' => workers.to_s }
      return env if @project.rspec?

      recorder = File.join(__dir__, 'recorder.rb')
      env.merge('SEED' => @options[:seed].to_s, 'TRY_RECORD' => record, 'RUBYOPT' => "-r#{recorder}")
    end

    def read(root, record, title: nil, copy: nil, exit_status: nil)
      # RSpec still reports what it got to.
      raise Unusable, "#{title}: not done in #{@project.timeout} s" if exit_status == 124

      results = Results.public_send(@project.rspec? ? :of_rspec : :of_minitest, record, root: root)
      if results.names.empty?
        raise Unusable,
              "#{title}: no tests, #{results.outside} errors outside of them: #{copy.log(title)}"
      end

      results
    rescue Errno::ENOENT, JSON::ParserError
      raise unless copy

      raise Unusable, "#{title}: no results, exit status #{exit_status}: #{copy.log(file(title))}"
    end

    def summary(upstream, runs)
      runs.each { |run| explain(run) if run.differences.any? }
      serial, parallel = runs.partition { |run| run.title == 'serial' }
      cells = [@project.name, "`#{@project.sha[0, 7]}`", upstream.results.size, upstream.results.failed.size,
               verdict(serial), verdict(parallel)]
      @out.puts "\n| #{cells.join(' | ')} |\n\n"
    end

    def explain(run)
      left_out = run.differences.size - SHOWN
      @out.puts "\n  #{run.title}, against upstream:"
      run.differences.first(SHOWN).each { |line| @out.puts "    #{line}" }
      @out.puts "    and #{left_out} more" if left_out.positive?
    end

    def verdict(runs)
      return 'not run' if runs.empty?

      counts = runs.map { |run| run.differences.size }
      counts.all?(&:zero?) ? 'same' : "#{counts.join(', ')} different"
    end

    def say(text) = @out.puts("  #{text}")
  end

  # The command line.
  module Command
    def self.run(argv)
      options = { runs: 3, workers: Etc.nprocessors, seed: 1 }
      names = parser.parse(argv, into: options)
      projects = Project.all
      return list(projects) if names.empty?

      missing = names - projects.map(&:name)
      abort "bin/try: no #{missing.join(', ')} in #{Project::FILE}" if missing.any?

      projects.select { |project| names.include?(project.name) }.map { |project| try(project, options) }.all? ? 0 : 1
    end

    def self.parser
      OptionParser.new do |parser|
        parser.banner = 'usage: bin/try [options] PROJECT...'
        parser.on('--runs N', Integer, 'runs in parallel (3)')
        parser.on('--workers N', Integer, 'in each of them (one for each CPU)')
        parser.on('--seed N', Integer, 'for all runs (1)')
        parser.on('--only KIND', %w[serial parallel],
                  'on ours only, against the last run on upstream. With --time, `parallel` leaves out one process')
        parser.on('--fresh', 'with new copies')
        parser.on('--time', 'how long they take, in turns, and nothing about results; on an idle machine')
      end
    end

    def self.list(projects)
      projects.each do |project|
        puts [project.name.ljust(24), project.framework.ljust(9), project.repository].join(' ')
      end
      0
    end

    # Whether it is the same. One that cannot run says nothing about the others.
    def self.try(project, options)
      puts "#{project.name} (#{project.repository} #{project.sha[0, 7]})"
      return Timing.new(project, options, File.join(Trial::BASE, project.copies)).call if options[:time]

      Trial.new(project, options).call
    rescue Unusable => e
      puts "  not run: #{e.message}"
      false
    end
  end
end

$stdout.sync = true
exit PublicSuites::Command.run(ARGV) if $PROGRAM_NAME == __FILE__
