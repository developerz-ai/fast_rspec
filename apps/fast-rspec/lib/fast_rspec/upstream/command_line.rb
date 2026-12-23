# frozen_string_literal: true

module FastRspec
  module Upstream
    # What this process was started with, after the interpreter. Ruby keeps the program's name and
    # ARGV, which programs such as `m` have emptied by the time a test file loads. Its own options
    # and the text behind `-e`, where Rake tasks put the whole suite, only the system still knows.
    module CommandLine
      # JRuby is a Java program, whose options come before those for Ruby.
      JAVA_MAIN = /\Aorg\.jruby\.(?:main\.)?Main\z/
      # Options of Ruby whose value may be the next word, alone or behind others: `-wI lib`.
      WORD_FOLLOWS = /\A-[acdlnpsvwy]*[CEIXr]\z/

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

        # Where the program is: a directory behind `-I` may have its name, too.
        def place_of(name, command)
          [nil, *command].each_cons(2).find_index do |before, word|
            File.basename(word) == name && !word.start_with?('-') && !before&.match?(WORD_FOLLOWS)
          end
        end

        # Splits a line that has lost its quotes: what `ps` prints, or the title that `bundle exec`
        # gives the process. ARGV still has them, unless the program changed it. Then there is nothing to
        # start over with if words may be one argument: `-n '/a b/'` in pieces selects other tests.
        def parse(line, program: $PROGRAM_NAME, argv: ARGV)
          before, after = line.b.split(/(?:\A| )#{Regexp.escape(program.b)}(?: |\z)/n, 2)
          return unless after

          options = ruby_arguments(before.split)
          given = argv.join(' ').b.rstrip
          return unless options.all? { |option| option.start_with?('-') }

          if program == '-e'
            return unless after.end_with?(given)

            return [*options, '-e', after.delete_suffix(given).rstrip.delete_suffix(' --'), '--', *argv]
          end
          return [*options, program, *argv] if after == given

          words = after.split
          [*options, program, *words] if words.one? || apart?(words)
        end

        private

        # Whether these are surely as many arguments: options, their numbers, and Ruby files, with or without a
        # line. A name after an option may go on in the next word.
        def apart?(words)
          files = words.map { |word| word.match?(/\.rb(?::\d+)*\z/) && File.file?(word.sub(/(?::\d+)+\z/, '')) }
          words.each_with_index.all? do |word, index|
            next true if word.start_with?('-')
            next files[index] unless index.positive? && words[index - 1].start_with?('-')

            word.match?(/\A\d+\z/) || (files[index] && index == words.size - 1)
          end
        end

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
