# frozen_string_literal: true

require_relative 'test'
require_relative 'infect'
require_relative 'describe'

module Minitest
  # A value under expectation, tied to the test that counts the assertion.
  Expectation = Struct.new(:target, :ctx)

  class Spec < Test
    # Class-level vocabulary. `extend` it to write specs in any Test subclass.
    module DSL
      # [matcher, class] pairs; the first match decides what a top-level describe inherits from.
      TYPES = [[//, Spec]] # rubocop:disable Style/MutableConstant -- register_spec_type adds to it

      attr_reader :desc

      # register_spec_type(/Controller$/, ControllerSpec), or a class and a block that matches.
      def register_spec_type(*args, &block)
        TYPES.unshift(block ? [block, args.first] : args.first(2))
      end

      def spec_type(desc, *additional)
        TYPES.find do |matcher, _klass|
          matcher.respond_to?(:call) ? matcher.call(desc, *additional) : matcher === desc.to_s # rubocop:disable Style/CaseEquality
        end.last
      end

      def describe_stack = Thread.current[:describe_stack] ||= []

      def children = @children ||= []

      def nuke_test_methods!
        public_instance_methods.grep(/^test_/).each { |name| undef_method(name) }
      end

      # One per describe; the outer ones run first. +_type+ is accepted for RSpec habits.
      def before(_type = nil, &block)
        define_method(:setup) do
          super()
          instance_eval(&block)
        end
      end

      def after(_type = nil, &block)
        define_method(:teardown) do
          instance_eval(&block)
          super()
        end
      end

      def it(desc = 'anonymous', &block)
        block ||= proc { skip '(no tests defined)' }
        @specs = (@specs || 0) + 1
        name = format('test_%<number>04d_%<desc>s', number: @specs, desc: desc)

        # Nested describes inherit from this class but must not run its tests.
        inheriting = children.reject { |child| child.public_method_defined?(name) }
        define_method(name, &block)
        inheriting.each { |child| child.undef_method(name) }
        name
      end
      alias specify it

      def let(name, &block)
        name = name.to_s
        problem = if name.start_with?('test') then "begin with 'test'"
                  elsif name != 'subject' && Spec.method_defined?(name) then 'override a method in Minitest::Spec'
                  end
        raise ArgumentError, "let '#{name}' cannot #{problem}. Please use another name." if problem

        define_method(name) do
          @_memoized ||= {}
          @_memoized.fetch(name) { @_memoized[name] = instance_eval(&block) }
        end
      end

      def subject(&) = let(:subject, &)

      def create(name, desc)
        spec = Class.new(self) do
          @name = name
          @desc = desc
          nuke_test_methods!
        end
        children << spec
        spec
      end

      def name = defined?(@name) ? @name : super
      alias to_s name
      alias inspect name

      module InstanceMethods
        # Wraps a value, or a block for the expectations that call it: `_(1 + 1).must_equal 2`.
        def _(value = nil, &block) = Expectation.new(block || value, self)
        alias value _
        alias expect _

        if Minitest.legacy_api?
          def before_setup
            super
            Thread.current[:current_spec] = self
          end
        end
      end

      def self.extended(base)
        base.include(InstanceMethods)
      end
    end

    extend DSL

    TYPES = DSL::TYPES

    class << self
      def define_expectation(owner, assertion, new_name, placement)
        by_block = placement == :block
        value_first = placement && !by_block
        owner.define_method(new_name) do |*args|
          raise "Calling ##{new_name} outside of test." unless ctx

          if value_first
            ctx.__send__(assertion, target, *args)
          elsif by_block && target.is_a?(Proc)
            ctx.__send__(assertion, *args, &target)
          else
            ctx.__send__(assertion, args.first, target, *args.drop(1))
          end
        end
        owner.__send__(:ruby2_keywords, new_name)
      end
    end

    if Minitest.legacy_api?
      class << self
        # The spec running on this thread.
        def current = Thread.current[:current_spec]

        # minitest 5 also has them on every object, deprecated: `(1 + 1).must_equal 2`.
        def define_global_expectation(owner, new_name, by_block)
          wrapper = by_block ? '_{obj.method}' : '_(obj)'
          owner.define_method(new_name) do |*args|
            where = Minitest.filter_backtrace(caller).first.split(':in ', 2).first
            Kernel.warn "DEPRECATED: global use of #{new_name} from #{where}. " \
                        "Use #{wrapper}.#{new_name} instead. This will fail in Minitest 6."
            Expectation.new(self, Spec.current).__send__(new_name, *args)
          end
          owner.__send__(:ruby2_keywords, new_name)
        end
      end

      def initialize(name)
        super
        Thread.current[:current_spec] = self
      end
    end
  end
end

require_relative 'expectations'

if Minitest.legacy_api?
  Object.include(Minitest::Expectations) unless ENV['MT_NO_EXPECTATIONS']
else
  Minitest::Expectation.include(Minitest::Expectations)
end
