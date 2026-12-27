# frozen_string_literal: true

require 'digest'

module FastRspec
  module Impact
    # The part of a Ruby file that runs when it is loaded: all but the bodies of its methods and lambdas, which
    # leave a trace of their own when they run. Two versions with the same outline differ only in there, or in
    # comments. Of a test file it is what the file does for others than its own tests: constants, helpers,
    # shared examples.
    class Outline
      GROUPS = %i[describe context feature example_group xdescribe xcontext xfeature fdescribe fcontext ffeature].freeze
      # Whoever calls these in a group of tests does so for that group.
      OWN = %i[
        it specify example scenario its xit xspecify xexample xscenario fit fspecify fexample fscenario pending skip
        let let! subject subject! before after around append_before prepend_before append_after prepend_after
        include extend include_context include_examples it_behaves_like it_should_behave_like
        test setup teardown should should_not should_eventually fixtures private protected public
        attr_reader attr_writer attr_accessor parallelize_me!
      ].freeze
      LOOPS = %i[each each_with_index each_pair times].freeze
      # What a test class inherits from, or is called. One without a superclass is there already, and everybody's.
      TEST_CLASS = /(?:Test|TestCase|Spec)\z/

      # Ruby has Prism since 3.3. Without it every change is one to the whole file. Not loaded here, as a run that finds
      # nothing to do has no use for it, and takes a quarter less without.
      def self.available?
        $LOAD_PATH.resolve_feature_path('prism') || require('prism')
        true
      rescue LoadError
        false
      end

      # What a Record keeps: the digest and the two below.
      def self.summary(source, name, tests:)
        new(source, name, tests: tests).then { |outline| [outline.digest, outline.omitted, outline.requires] }
      end

      # The lines at which the methods and lambdas begin whose bodies are left out. Nil if the file is not valid.
      attr_reader :omitted

      # Features, and the paths of files that are required by their place. What the file requires counts for others
      # only if no other does so.
      attr_reader :requires

      def initialize(source, name, tests: false)
        require 'prism'
        @name = name
        @tests = tests
        @requires = []
        @result = Prism.parse(source)
        @comments = @result.comments.map { |comment| range(comment) }
        @omitted = [] unless @result.failure?
        @text = @omitted ? text : source
      end

      def digest = Digest::SHA256.hexdigest(@text)[0, 32]

      private

      def text
        settings = @result.magic_comments.map { |comment| "#{comment.key}: #{comment.value}" } unless @tests
        [*settings, *outline(@result.value.statements), @result.data_loc&.slice].compact.join("\n")
      end

      # Statement by statement, as what is between them does not matter.
      def outline(node, group: false)
        case node
        when nil then []
        when Prism::StatementsNode then node.body.flat_map { |child| outline(child, group: group) }
        when Prism::ClassNode then class_outline(node, group)
        when Prism::ModuleNode then ["module #{node.constant_path.slice}", *outline(node.body), 'end']
        when Prism::SingletonClassNode then ["class << #{node.expression.slice}", *outline(node.body), 'end']
        when Prism::CallNode then call_outline(node, group)
        when Prism::DefNode then group ? [] : [slice(node)]
        else [slice(node)]
        end
      end

      def class_outline(node, group)
        parent = node.superclass
        if @tests && !group && parent && [node.constant_path, parent].any? { |name| name.slice.match?(TEST_CLASS) }
          return outline(node.body, group: true)
        end

        ["class #{node.constant_path.slice} < #{slice(parent) if parent}", *outline(node.body), 'end']
      end

      def call_outline(node, group)
        body = node.block.body if node.block.is_a?(Prism::BlockNode)
        return [slice(node)] unless @tests
        return outline(body, group: true) if group?(node)
        return group ? own_outline(node, body) : require_outline(node) unless node.receiver && !group

        [slice(node)]
      end

      def group?(node)
        GROUPS.include?(node.name) && node.block && (node.receiver.nil? || node.receiver.slice == 'RSpec')
      end

      def own_outline(node, body)
        return [] if node.receiver.nil? && OWN.include?(node.name)
        return [] if node.receiver.is_a?(Prism::SelfNode) && node.attribute_write?

        LOOPS.include?(node.name) && outline(body, group: true).empty? ? [] : [slice(node)]
      end

      def require_outline(node)
        argument = node.arguments&.arguments&.first if %i[require require_relative].include?(node.name)
        return [slice(node)] unless argument.is_a?(Prism::StringNode)

        path = argument.unescaped
        @requires << (node.name == :require ? path : File.expand_path("../#{path}", "/#{@name}"))
        []
      end

      # The source of a statement without the bodies and comments in it, and with its heredocs, which are
      # somewhere below it.
      def slice(node)
        heredocs = []
        cuts = bodies(node, heredocs)
        first = node.location.start_offset
        last = node.location.end_offset
        cuts += @comments.drop(@comments.bsearch_index { |comment| comment.begin >= first } || @comments.size)
                         .take_while { |comment| comment.end <= last }
        [source_without(cuts, first, last), *heredocs].join("\n")
      end

      def source_without(cuts, first, last)
        source = @result.source.source
        kept = +''
        cuts.sort_by(&:begin).each do |cut|
          kept << source.byteslice(first, cut.begin - first) if cut.begin > first
          first = [first, cut.end].max
        end
        kept << source.byteslice(first, last - first) if last > first
        kept
      end

      # Of the methods and lambdas in there. Adds the text of the heredocs that are in none of them.
      def bodies(node, heredocs)
        case node
        when Prism::DefNode, Prism::LambdaNode
          @omitted << node.location.start_line
          return (node.parameters ? bodies(node.parameters, heredocs) : []) << body(node)
        when Prism::StringNode, Prism::XStringNode
          heredocs << node.content_loc.slice if heredoc?(node)
        when Prism::InterpolatedStringNode, Prism::InterpolatedXStringNode
          heredocs << node.parts.map(&:slice).join if heredoc?(node)
        end
        node.compact_child_nodes.flat_map { |child| bodies(child, heredocs) }
      end

      # From the end of the signature on, so that not even the number of lines matters.
      def body(node)
        return node.opening_loc.end_offset...node.closing_loc.start_offset if node.is_a?(Prism::LambdaNode)

        signature = node.equal_loc || node.rparen_loc || node.parameters&.location || node.name_loc
        signature.end_offset...(node.end_keyword_loc&.start_offset || node.location.end_offset)
      end

      def heredoc?(node) = node.opening_loc&.slice&.start_with?('<<')

      def range(node) = node.location.start_offset...node.location.end_offset
    end
  end
end
