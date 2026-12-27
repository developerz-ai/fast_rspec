# frozen_string_literal: true

require 'coverage'
require 'tmpdir'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # The branches and methods of source that is not run. Ruby itself says: it is compiled under
  # Coverage, which lists every branch, and a `throw` ahead of it keeps any of it from running.
  # Methods are listed only once defined, so those come from the compiled code. Lines are asked
  # for like the branches where Coverage has no `line_stub`.
  module StaticCoverageExtractor
    EMPTY = { 'branches' => {}, 'methods' => {} }.freeze
    NAME = '/simplecov-static-extractor.rb'
    private_constant :NAME

    module_function

    # TruffleRuby measures lines only.
    def available? = Coverage.supported?(:methods)

    # { 'branches' => ..., 'methods' => ... } as Coverage would have it, all uncalled. Empty for
    # source that does not compile.
    def call(source)
      return EMPTY if !available? || runs_first?(source)

      quietly { tables(source) }
    rescue SyntaxError, EncodingError
      EMPTY
    end

    # Where a file has conditions (lines) and methods (names with lines); nil for one that cannot
    # be asked, such as a template.
    def positions(source_file)
      return if Directive::Template.template?(source_file.filename)

      tables = call(source_file.src.join)
      return if tables.equal?(EMPTY)

      { branches: tables['branches'].keys.to_set { |key| key[2] },
        methods: tables['methods'].keys.to_set { |key| key[1, 2] } }
    end

    # For each of these files the lines with code, as 0, unless it does not compile. For TruffleRuby, which has no
    # `line_stub`: it measures files only, and takes long to begin with that, so all are measured together.
    def line_stubs(paths)
      Dir.mktmpdir('simplecov') do |directory|
        copies = paths.each_with_index.to_h { |path, index| [File.join(File.realpath(directory), "#{index}.rb"), path] }
        measured = quietly { measure(lines: true) { copies.each { |copy, path| load_copy(copy, path) } } }
        copies.to_h { |copy, path| [path, measured.dig(copy, :lines)&.drop(1)] }.compact
      end
    end

    def load_copy(copy, path)
      source = SourceFile::Reader.read(path).join
      return if runs_first?(source)

      File.write(copy, "throw :compiled\n#{source}")
      catch(:compiled) { load copy }
    rescue SyntaxError, SystemCallError
      nil
    end

    # A `BEGIN { }` would run before the `throw`. Hardly any source has that word.
    def runs_first?(source)
      return false unless source.b.include?('BEGIN')

      require 'ripper'
      tree = Ripper.sexp(source)
      tree.nil? || tree.flatten.include?(:BEGIN)
    end

    # What Coverage has of the source that the block compiles. It may be running for someone else, who must not
    # lose what it counted.
    def measure(**modes)
      running = Coverage.running?
      Coverage.start(**modes) unless running
      begin
        yield
      ensure
        measured = running ? Coverage.peek_result : Coverage.result
      end
      measured
    end

    # For source that is not run.
    def compile(source) = eval(source, TOPLEVEL_BINDING.dup, NAME, 0) # rubocop:disable Security/Eval

    if RUBY_ENGINE == 'jruby'
      TYPES = { 'MODULE_BODY' => :class, 'CLASS_BODY' => :class, 'METACLASS_BODY' => :class,
                'INSTANCE_METHOD' => :method, 'CLASS_METHOD' => :method }.freeze
      private_constant :TYPES

      # The compiled code is that of a block, which nothing calls. It knows columns only when compiled under Coverage.
      def tables(source)
        require 'jruby'
        block = nil
        body = source[/\A.*?(?=^__END__$)/m] || source
        measured = measure(branches: true, methods: true, eval: true) { block = compile("proc {\n#{body}\n}") }
        { 'branches' => measured.dig(NAME, :branches) || {},
          'methods' => methods(JRuby.reference(block).block.body.scope, source.lines) }
      end

      # Yields the type of each part of the code, its name, where it is, and the code of the part. Lines count
      # from 0 here. There is no column for a class, so its name is the one that its first line has.
      def each_part(code, lines)
        code.lexical_scopes.each do |part|
          type = TYPES[part.scope_type.to_s]
          name = part.name
          name = lines[part.line][/\b(?:class|module)\s+(?:::)?([\w:]*\b#{name})\b/, 1] if type == :class
          yield type, name, [part.line + 1, part.start_column, part.end_line + 1, part.end_column], part
        end
      end
    else
      def tables(source)
        measured = measure(branches: true, eval: true) { catch(:compiled) { compile("throw :compiled\n#{source}") } }
        { 'branches' => measured.dig(NAME, :branches) || {},
          'methods' => methods(RubyVM::InstructionSequence.compile(source), source.lines) }
      end

      def each_part(code, lines)
        code.each_child do |part|
          _magic, _major, _minor, _format, misc, _label, _path, _real_path, _line, type = part.to_a
          line, column, = position = misc[:code_location]
          name = part.label.to_sym
          name = lines[line - 1].byteslice(column..)[/\A(?:class|module)\s+(?:::)?([A-Z][\w:]*)/, 1] if type == :class
          yield type, name, position, part
        end
      end
    end

    # A `class << self` has no name: its methods are reported under the class.
    def methods(code, lines, scope = [], found = {})
      each_part(code, lines) do |type, name, position, part|
        next methods(part, lines, scope + [name], found) if type == :class

        found[[owner(scope), name, *position]] = 0 if type == :method
        methods(part, lines, scope, found)
      end
      found
    end

    def owner(scope) = scope.any? ? scope.compact.join('::') : 'Object'

    def quietly
      verbose = $VERBOSE
      $VERBOSE = nil
      yield
    ensure
      $VERBOSE = verbose
    end
    private_class_method :load_copy, :runs_first?, :measure, :compile, :tables, :each_part, :methods, :owner, :quietly
  end
end
