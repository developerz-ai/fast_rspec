# frozen_string_literal: true

module FastRspec
  class Doctor
    # The lines of a Gemfile or a gemspec that name gems. Only what is plain to see counts as one: the name is written
    # out, and there is nothing around the line but groups and the like.
    class GemLines
      # Such a line, or a block of them. `from` and `to` are places in the text, `arguments` those of the call, as far
      # as they are written out, `parent` is the block around it.
      Statement = Struct.new(:call, :arguments, :from, :to, :parent, :block, keyword_init: true) do
        def gem = arguments.first
        def options = arguments.last.is_a?(Hash) ? arguments.last : {}

        # Whether the gem is another one than RubyGems has under this name.
        def own_source? = options.keys.intersect?(SOURCES) || (!parent.nil? && parent.from_elsewhere?)
        def from_elsewhere? = %w[source path git github].include?(call) || (!parent.nil? && parent.from_elsewhere?)

        # Whether a line in this block is in just these groups.
        def for?(groups)
          call == 'new' || (call == 'group' && parent.nil? && arguments.all?(Symbol) && arguments.sort == groups.sort)
        end
      end

      SOURCES = %i[git github gitlab gist bitbucket path source branch ref tag].freeze
      # What may be around a line.
      BLOCKS = %w[group source platforms platform path git github new].freeze
      # The syntax tree's nodes for a call with arguments.
      CALLS = %i[command command_call method_add_arg].freeze
      # An argument that is not written out.
      UNKNOWN = Object.new.freeze

      OPENING = %i[on_lparen on_lbracket on_lbrace on_embexpr_beg].freeze
      CLOSING = %i[on_rparen on_rbracket on_rbrace on_embexpr_end].freeze
      BLANK = %i[on_sp on_nl on_ignored_nl on_comment].freeze
      # After one of these a line goes on below a comment.
      UNFINISHED = %i[on_comma on_op on_label].freeze

      attr_reader :lines, :blocks

      # `call` is what names a gem: `gem`, or `add_development_dependency` in a gemspec.
      def initialize(source, call)
        @source = source
        @call = call
        @blocks, @lines = source.parses? ? read(source.tree.last, nil).partition(&:block) : [[], []]
      end

      def named(gem) = @lines.select { |line| line.gem == gem }
      def names = @lines.map(&:gem)
      def in(groups) = @lines.select { |line| line.parent ? line.parent.for?(groups) : groups == [:default] }

      # Whether the project is a gem itself.
      def library? = @source.parses? && @source.tree.last.any? { |node| call_in(node)&.first == 'gemspec' }

      # Why an edit could go wrong, if it is about these gems.
      def obstacle(gems)
        return 'Ruby cannot parse it' unless @source.parses?
        return 'it evaluates another file' if evaluates?

        hidden = hidden_gems
        return 'not every gem in it is written out' if hidden.include?(nil)

        inside = (hidden & gems).first
        "the line with #{inside} depends on a condition" if inside
      end

      # Where what is in a block begins, and where the block ends if there is nothing in it.
      def inside(block)
        tokens = tokens_from(block.from)
        opening = tokens.index { |_, type, text| type == :on_lbrace || (type == :on_kw && text == 'do') }
        place, type, text = tokens.drop(opening + 1).find { |_, kind| kind == :on_comment || !BLANK.include?(kind) }
        closed = type == :on_rbrace || (type == :on_kw && text == 'end')
        [tokens[opening + 1].first, (place + text.bytesize if closed)]
      end

      private

      def read(nodes, parent)
        nodes.flat_map do |node|
          call, arguments, body = call_in(node)
          next [] unless body ? BLOCKS.include?(call) : call == @call && arguments.first.is_a?(String)

          from = @source.offset(first_place(node))
          statement = Statement.new(call: call, arguments: arguments, from: from, parent: parent, block: !body.nil?)
          next [statement, *read(body, statement)] if body

          statement.to = end_of_line(from)
          statement
        end
      end

      # The name of the method that is called there, its arguments and the statements in its block.
      def call_in(node)
        case node
        in [:command | :command_call, *, [:@ident, name, _], arguments] then [name, literals(arguments)]
        in [:method_add_arg, call, arguments] then [call_in(call)&.first, literals(arguments)]
        in [:call | :fcall | :vcall, *, [:@ident, name, _]] then [name, []]
        in [:method_add_block, call, [_, _, inside]] then [*(call_in(call) || [nil, []]), statements(inside)]
        else nil
        end
      end

      # None for a block with a `rescue`.
      def statements(inside)
        return inside unless inside.first == :bodystmt

        inside in [_, body, nil, nil, nil]
        body
      end

      def literals(node)
        case node
        in [:arg_paren, nil] then []
        in [:arg_paren, inner] then literals(inner)
        in [:args_add_block, [[_, *], *], false | nil] then node[1].map { |argument| literal(argument) }
        else [UNKNOWN]
        end
      end

      def literal(node)
        case node
        in [:string_literal, [:string_content, [:@tstring_content, text, _]]] then text
        in [:symbol_literal, [:symbol, [_, name, _]]] then name.to_sym
        in [:var_ref, [:@kw, 'false', _]] then false
        in [:bare_assoc_hash, pairs] then pairs.to_h { |pair| option(pair) }
        else UNKNOWN
        end
      end

      def option(pair)
        case pair
        in [:assoc_new, [:@label, name, _], value] then [name.delete_suffix(':').to_sym, literal(value)]
        in [:assoc_new, [:symbol_literal, [:symbol, [_, name, _]]], value] then [name.to_sym, literal(value)]
        else [UNKNOWN, UNKNOWN]
        end
      end

      # The names of the gems in lines that are not plain, nil for one that is not written out.
      def hidden_gems
        found = []
        walk(@source.tree) do |node|
          next unless CALLS.include?(node.first)

          call, arguments = call_in(node)
          found << (arguments.first if arguments.first.is_a?(String)) if call == @call
        end
        names.each { |gem| found.delete_at(found.index(gem)) }
        found
      end

      def walk(node, &)
        yield node
        node.each { |child| walk(child, &) if child.is_a?(Array) }
      end

      def evaluates? = tokens.any? { |_, type, text| type == :on_ident && text == 'eval_gemfile' }

      # [line, column]
      def first_place(node)
        return node if node.size == 2 && node.all?(Integer)

        node.each do |child|
          place = first_place(child) if child.is_a?(Array)
          return place if place
        end
        nil
      end

      def tokens = @tokens ||= @source.tokens.map { |place, type, text| [@source.offset(place), type, text] }
      def tokens_from(place) = tokens.drop_while { |token| token.first < place }

      # The end of what begins there: of its last token that is no comment.
      def end_of_line(from)
        depth = 0
        last = nil
        tokens_from(from).each do |place, type, text|
          break if depth.zero? && ends?(type, text, last)

          depth += 1 if OPENING.include?(type)
          depth -= 1 if CLOSING.include?(type)
          last = [type, place + text.bytesize] unless BLANK.include?(type)
        end
        last.last
      end

      def ends?(type, text, last)
        case type
        when :on_nl, :on_semicolon, *CLOSING then true
        when :on_comment then !UNFINISHED.include?(last.first)
        when :on_kw then text == 'end' && last.first != :on_symbeg
        end
      end
    end
  end
end
