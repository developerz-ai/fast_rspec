# frozen_string_literal: true

module Minitest
  # Runs each test file in a process of its own, to find the ones that need another file.
  class IsolatedRuns
    Run = Struct.new(:file, :output, :seconds, :passed) do
      def to_s = format('%<seconds>.2fs: %<file>s', seconds: seconds, file: file)
    end

    def initialize(files, threads:, times_file:)
      @files = files
      @threads = threads
      @times_file = times_file
    end

    # The block runs a file as a subprocess and returns its output. True if all of them passed.
    def call(&)
      started = Time.now
      runs = run_all(&).sort_by(&:file)
      puts 'done', format('Ran in %.2f seconds', Time.now - started)
      save_times(runs) if @times_file

      good, bad = runs.partition(&:passed)
      print_section('Good tests', good)
      print_section('Bad tests', bad)
      puts '', '# Bad Test Output:', '' if bad.any?
      bad.each { |run| puts '', "# #{run.file}:", run.output }
      bad.empty?
    end

    private

    def run_all
      queue = Thread::Queue.new(@files).close
      done = Thread::Queue.new
      workers = Array.new(@threads) do
        Thread.new do
          while (file = queue.pop)
            started = Time.now
            output = yield file
            passed = $?.success? # rubocop:disable Style/SpecialGlobalVars -- the English name needs a require
            $stderr.print(passed ? '.' : 'x')
            done << Run.new(file, output, Time.now - started, passed)
          end
        end
      end
      workers.each(&:join)
      Array.new(done.size) { done.pop }
    end

    def print_section(title, runs)
      puts '', "# #{title}:", '', runs unless runs.empty?
    end

    def save_times(runs)
      require 'json'
      File.write(@times_file, "#{JSON.pretty_generate(runs.to_h { |run| [run.file, run.seconds] })}\n")
    end
  end
end
