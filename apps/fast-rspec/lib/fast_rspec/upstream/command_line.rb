# frozen_string_literal: true

module FastRspec
  module Upstream
    # What this process was started with, after the interpreter. Ruby keeps the program's name and
    # ARGV, which programs such as `m` have emptied by the time a test file loads. Its own options
    # and the text behind `-e`, where Rake tasks put the whole suite, only the system still knows.
    module CommandLine
      # JRuby is a Java program, whose options come before those for Ruby.
      JAVA_MAIN = /\Aorg\.jruby\.(?:main\.)?Main\z/

      class << self
        # What would start this suite by itself, if `fast_rspec` has started it in its own process. The command line of
        # that one may stand for other suites as well.
        attr_accessor :given

        # nil if it cannot be told or repeated, as with a program that came from a pipe. Also in a
        # fork, which would start over what its parent does.
        def current
          return given.dup if given
          return unless $PROGRAM_NAME == '-e' || File.file?($PROGRAM_NAME)

          own = read(Process.pid)
          return if own.empty? || own == read(Process.ppid)

          own.size > 1 ? ruby_arguments(own) : parse(own.first)
        end

        # Whether the system tells at all, which Windows does not.
        def known? = !read(Process.pid).empty?

        # Splits a line that has lost its quotes: what `ps` prints, or the title that `bundle exec`
        # gives the process. ARGV still has them, unless the program changed it.
        def parse(line, program: $PROGRAM_NAME, argv: ARGV)
          before, after = line.b.split(/(?:\A| )#{Regexp.escape(program.b)}(?: |\z)/n, 2)
          return unless after

          options = ruby_arguments(before.split)
          given = argv.join(' ').b.rstrip
          return unless options.all? { |option| option.start_with?('-') }
          return [*options, program, *(after == given ? argv : after.split)] unless program == '-e'
          return unless after.end_with?(given)

          [*options, '-e', after.delete_suffix(given).rstrip.delete_suffix(' --'), '--', *argv]
        end

        private

        def read(pid)
          words = File.binread("/proc/#{pid}/cmdline").delete_suffix("\0").split("\0", -1)
          # A title is padded to the length of what it replaced.
          words.drop(1).all?(&:empty?) ? words.first(1) : words
        rescue SystemCallError
          read_with_ps(pid)
        end

        # macOS and the BSDs.
        def read_with_ps(pid)
          line = IO.popen(['ps', '-ww', '-o', 'args=', '-p', pid.to_s], err: File::NULL, &:read).chomp
          line.empty? ? [] : [line]
        rescue SystemCallError
          []
        end

        def ruby_arguments(words) = words.drop((words.index { |word| word.match?(JAVA_MAIN) } || 0) + 1)
      end
    end
  end
end
