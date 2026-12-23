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
      # Those that can be given once more. The process is in the directory behind `-C` by now.
      REPEATABLE = /\A-[acdlnpsvwy]*[EIr]\z/
      # Options of Minitest, RSpec, Rails and `m` that nothing comes after, and those with a number.
      PLAIN = /\A(?:-[bpqrvw]|--(?:backtrace|no-plugins|pride|quiet|verbose|warnings)|--(?:line|seed)=\d+)\z/
      NUMBER_FOLLOWS = /\A(?:-[ls]|--(?:line|seed))\z/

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

          own.size > 1 ? without_directory(ruby_arguments(own)) : parse(own.first)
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
          before, after = around(program.b, line.b)
          return unless after

          options = ruby_arguments(before.split)
          given = argv.join(' ').b.rstrip
          return unless options?(options)

          if program == '-e'
            return unless after.end_with?(given)

            return [*options, '-e', after.delete_suffix(given).rstrip.delete_suffix(' --'), '--', *argv]
          end
          return [*options, program, *argv] if after == given

          words = after.split
          [*options, program, *words] if words.one? || apart?(words)
        end

        private

        # `-C DIR` has had its effect: from there a relative directory would lead somewhere else.
        def without_directory(words)
          options = [nil, *words].each_cons(2).take_while do |before, word|
            word.start_with?('-') || before&.match?(WORD_FOLLOWS)
          end
          place = options.index { |before, word| word.start_with?('-C') && !before&.match?(WORD_FOLLOWS) }
          return words unless place

          words.take(place) + without_directory(words.drop(words[place] == '-C' ? place + 2 : place + 1))
        end

        # Behind `-S`, where Ruby looks for the program in PATH, stands its name only.
        def around(program, line)
          whole, name = [program, File.basename(program)].map { |text| Regexp.escape(text) }
          line.split(/(?:(?:\A| )#{whole}|(?<= -S) #{name})(?: |\z)/n, 2)
        end

        # Whether these are surely options and their values: `-I my lib` is not.
        def options?(words)
          [nil, *words].each_cons(2).all? { |before, word| word.start_with?('-') || before&.match?(REPEATABLE) }
        end

        # Whether these are surely as many arguments. After any other option may come a name, which may go
        # on in the next word: `--name=adds 2`.
        def apart?(words)
          [nil, *words].each_cons(2).all? do |before, word|
            next word.match?(/\A\d+\z/) if before&.match?(NUMBER_FOLLOWS)

            word.match?(PLAIN) || word.match?(NUMBER_FOLLOWS) || ruby_file?(word) || File.directory?(word)
          end
        end

        # With or without a line.
        def ruby_file?(word) = word.match?(/\.rb(?::\d+)*\z/) && File.file?(word.sub(/(?::\d+)+\z/, ''))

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
