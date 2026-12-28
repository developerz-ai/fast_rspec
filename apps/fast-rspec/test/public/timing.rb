# frozen_string_literal: true

require_relative 'copy'

module PublicSuites
  # How long a project's suite takes: in one process of its own test stack, with the parallel runner that the project
  # uses, if it has one, and on ours. In turns, so that whatever else the machine does is shared by all. A first round
  # does not count: it is the one from which ours, and some of the others, learn how long the files take.
  class Timing
    Sample = Struct.new(:wall, :cpu, :status)

    def initialize(project, options, base, out: $stdout)
      @project = project
      @options = options
      @base = base
      @out = out
    end

    def call
      upstream, ours = %w[upstream ours].map { |stack| Copy.new(@project, stack, @base).tap(&:prepare) }
      samples = Hash.new { |all, title| all[title] = [] }
      upstream.ready do
        upstream.make_ready(@project.parallel_setup(@options[:workers]))
        ours.ready { rounds(upstream, ours) { |title, sample| samples[title] << sample } }
      end
      @out.puts "\n| #{[@project.name, *samples.map { |title, all| "#{title}: #{describe(all)}" }].join(' | ')} |\n\n"
      true
    end

    private

    def rounds(upstream, ours)
      (0..@options[:runs]).each do |round|
        ways(upstream, ours).each do |title, (copy, command, env)|
          sample = measure(copy, command, env)
          @out.puts "  round #{round}, #{title}: #{sample.wall.round(1)} s, CPU #{sample.cpu.round} s, " \
                    "exit status #{sample.status}"
          yield title, sample if round.positive?
        end
      end
    end

    def ways(upstream, ours)
      workers = @options[:workers]
      { 'one process' => [upstream, @project.command, {}],
        'its own runner' => [upstream, @project.parallel(workers), {}],
        'fast_rspec' => [ours, @project.command, { 'FAST_RSPEC_WORKERS' => workers.to_s }] }.select { |_, way| way[1] }
    end

    def measure(copy, command, env)
      before = cpu
      _, seconds, status = copy.run('timing', command, env)
      copy.restore
      Sample.new(seconds, cpu - before, status)
    end

    # Of all processes that have ended, and that their parents have waited for.
    def cpu = Process.times.then { |times| times.cutime + times.cstime }

    def describe(samples)
      walls = samples.map(&:wall).sort
      "#{median(walls).round(1)} s (#{walls.minmax.map { |wall| wall.round(1) }.join(' to ')}), " \
        "CPU #{median(samples.map(&:cpu)).round} s"
    end

    def median(values)
      sorted = values.sort
      middle = sorted.size / 2
      sorted.size.odd? ? sorted[middle] : sorted[middle - 1, 2].sum / 2
    end
  end
end
