# frozen_string_literal: true

require_relative '../minitest'
require_relative 'test_locations'

module Minitest
  # Splits a command line into files and flags. Directories expand to the files matching the
  # glob, `-path` takes paths away again, `@file` reads more arguments from a file.
  class VendoredPathExpander
    attr_accessor :args, :glob, :path

    # +path+ is what to use when the arguments name no files at all.
    def initialize(args, glob, path = '.')
      self.args = args
      self.glob = glob
      self.path = path
    end

    def expand_dirs_to_files(*dirs)
      files = dirs.flatten.flat_map do |entry|
        File.directory?(entry) ? Dir[File.join(entry, glob)].select { |file| File.file?(file) } : [entry]
      end
      files.sort.map { |file| _normalize(file) }
    end

    def _normalize(file)
      require 'pathname'
      Pathname.new(file).cleanpath.to_s.delete_prefix("#{Dir.pwd}/")
    end

    def process_file(path) = File.readlines(path, chomp: true)

    # Returns [files, flags].
    def process_args
      sorted = sort_args
      wanted = sorted.keys.difference([:flag]).empty? ? [path] : sorted[:wanted]
      files = expand_dirs_to_files(wanted) - expand_dirs_to_files(sorted[:unwanted].map { |arg| arg[1..] })
      [files, sorted[:flag]]
    end

    # For subclasses: takes out the flags that are theirs, returns the rest.
    def process_flags(flags) = flags

    # Yields each file; leaves only the unprocessed flags in `args`.
    def process(&)
      return enum_for(:process) unless block_given?

      pre_process
      files, flags = process_args
      args.replace(process_flags(flags))
      files.uniq.each(&)
      post_process
      self
    end

    def pre_process; end

    def post_process; end

    # +ignore+ is a file, or an IO, of gitignore-like patterns: `dir/`, `dir/*.rb` or `*glob*`.
    def filter_files(files, ignore)
      patterns = read_patterns(ignore)
      files.reject do |file|
        file = File.expand_path(file)
        patterns.any? { |pattern| ignored?(file, pattern) }
      end
    end

    private

    def sort_args
      sorted = Hash.new { |kinds, kind| kinds[kind] = [] }
      queue = args.dup
      while (arg = queue.shift)
        kind = classify(arg)
        sorted[kind] << arg
        queue.concat(process_file(arg[1..])) if kind == :list
      end
      sorted
    end

    def classify(arg)
      return :list if arg.start_with?('@')
      return :wanted if arg == '-' # stdin
      return File.exist?(arg[1..]) ? :unwanted : :flag if arg.start_with?('-')

      # `-n /./` is a pattern, though it names the root directory.
      File.exist?(arg) && File.expand_path(arg) != File.expand_path('/') ? :wanted : :flag
    end

    def read_patterns(ignore)
      return ignore.read.split("\n") if ignore.respond_to?(:read)

      File.exist?(ignore) ? File.readlines(ignore, chomp: true) : []
    end

    def ignored?(file, pattern)
      full = File.expand_path(pattern)
      return File.fnmatch?(full, file) unless pattern.include?('/')

      File.fnmatch?(full, pattern.end_with?('/') ? File.dirname(file) : file, File::FNM_PATHNAME)
    end
  end

  # The `minitest` command's arguments: also `file.rb:12`, `file.rb:12,30-40`, and ruby's
  # -I, -d and -w.
  class PathExpander < VendoredPathExpander
    TEST_GLOB = '**/{test_*,*_test,spec_*,*_spec}.rb'
    WITH_LINES = /\A(.*):([\d,-]+)\z/

    # { file => [line or range of lines] }
    attr_accessor :by_line

    def initialize(args = ARGV)
      super(args, TEST_GLOB, 'test')
      self.by_line = {}
    end

    def process_args
      args.map! do |arg|
        file, lines = arg.match(WITH_LINES)&.captures
        next arg unless file && File.exist?(file)

        file = _normalize(file)
        by_line[file] = lines.split(',').map { |line| parse_lines(line) }
        file
      end
      super
    end

    def process_flags(flags)
      flags.reject do |flag|
        case flag
        when /\A-I(.*)/ then $LOAD_PATH.prepend(*Regexp.last_match(1).split(':'))
        when /\A-d/ then $DEBUG = true
        when /\A-w/ then $VERBOSE = true
        end
      end
    end

    # Once the files are loaded the lines can be turned into names.
    def post_process
      return if by_line.empty?

      locations = TestLocations.new(by_line)
      exit!(1) if locations.report_missing
      args.push('-n', "/#{locations.pattern}/")
    end

    private

    def parse_lines(text)
      first, last = text.split('-', 2).map { |number| Integer(number, 10) }
      last ? first..last : first
    rescue ArgumentError, TypeError
      raise "unhandled argument format: #{text.inspect}"
    end
  end
end
