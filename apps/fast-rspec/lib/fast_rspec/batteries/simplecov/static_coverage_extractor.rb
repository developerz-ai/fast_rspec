# frozen_string_literal: true

require 'coverage'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # The branches and methods of source that is not run. Ruby itself says: it is compiled under
  # Coverage, which lists every branch, and a `throw` ahead of it keeps any of it from running.
  # Methods are listed only once defined, so those come from the compiled code.
  module StaticCoverageExtractor
    EMPTY = { 'branches' => {}, 'methods' => {} }.freeze

    module_function

    # Only CRuby measures branches and methods.
    def available? = RUBY_ENGINE == 'ruby'

    # { 'branches' => ..., 'methods' => ... } as Coverage would have it, all uncalled. Empty for
    # source that does not compile.
    def call(source)
      return EMPTY if !available? || runs_first?(source)

      quietly { { 'branches' => branches(source), 'methods' => methods(source) } }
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

    # A `BEGIN { }` would run before the `throw`. Hardly any source has that word.
    def runs_first?(source)
      return false unless source.b.include?('BEGIN')

      require 'ripper'
      tree = Ripper.sexp(source)
      tree.nil? || tree.flatten.include?(:BEGIN)
    end

    # Coverage may be running for someone else, who must not lose what it counted.
    def branches(source)
      name = '/simplecov-static-extractor.rb'
      running = Coverage.running?
      Coverage.start(branches: true, eval: true) unless running
      begin
        # rubocop:disable Security/Eval, Style/EvalWithLocation, Style/DocumentDynamicEvalDefinition -- compiled, not run
        catch(:compiled) { eval("throw :compiled\n#{source}", TOPLEVEL_BINDING.dup, name, 0) }
        # rubocop:enable Security/Eval, Style/EvalWithLocation, Style/DocumentDynamicEvalDefinition
      ensure
        measured = running ? Coverage.peek_result : Coverage.result
      end
      measured.dig(name, :branches) || {}
    end

    def methods(source)
      found = {}
      collect_methods(RubyVM::InstructionSequence.compile(source), source.lines, [], found)
      found
    end

    def collect_methods(code, lines, scope, found)
      code.each_child do |child|
        _magic, _major, _minor, _format, misc, _label, _path, _real_path, _line, type = child.to_a
        position = misc[:code_location]
        next collect_methods(child, lines, scope + [opened(lines, position)], found) if type == :class

        found[[owner(scope), child.label.to_sym, *position]] = 0 if type == :method
        collect_methods(child, lines, scope, found)
      end
    end

    # The class or module that begins at a position; nil for `class << self`, whose methods are
    # reported under the class.
    def opened(lines, (line, column))
      lines[line - 1].byteslice(column..)[/\A(?:class|module)\s+(?:::)?([A-Z][\w:]*)/, 1]
    end

    def owner(scope) = scope.any? ? scope.compact.join('::') : 'Object'

    def quietly
      verbose = $VERBOSE
      $VERBOSE = nil
      yield
    ensure
      $VERBOSE = verbose
    end
    private_class_method :runs_first?, :branches, :methods, :collect_methods, :opened, :owner, :quietly
  end
end
