# frozen_string_literal: true

require 'fast_rspec/rspec/mocks/syntax'

module RSpec
  module Mocks
    # `RSpec.configure { |c| c.mock_with(:rspec) { |mocks| ... } }`
    class Configuration
      attr_accessor :allow_message_expectations_on_nil
      attr_reader :verifying_double_callbacks
      attr_writer :yield_receiver_to_any_instance_implementation_blocks, :verify_doubled_constant_names,
                  :transfer_nested_constants, :color

      def initialize
        @allow_message_expectations_on_nil = nil
        @yield_receiver_to_any_instance_implementation_blocks = true
        @verify_doubled_constant_names = false
        @transfer_nested_constants = false
        @verify_partial_doubles = false
        @verifying_double_callbacks = []
        @color = false
      end

      def yield_receiver_to_any_instance_implementation_blocks?
        @yield_receiver_to_any_instance_implementation_blocks
      end

      def verify_doubled_constant_names? = !!@verify_doubled_constant_names
      def transfer_nested_constants? = !!@transfer_nested_constants
      def verify_partial_doubles? = @verify_partial_doubles

      def verify_partial_doubles=(value)
        @verify_partial_doubles = !!value
      end

      def before_verifying_doubles(&block)
        verifying_double_callbacks << block
      end
      alias when_declaring_verifying_double before_verifying_doubles

      # Belongs to the running example rather than to the configuration, hence not kept here.
      def temporarily_suppress_partial_double_verification
        WorkerState.current.partial_double_verification_suppressed
      end

      def temporarily_suppress_partial_double_verification=(value)
        WorkerState.current.partial_double_verification_suppressed = value
      end

      def add_stub_and_should_receive_to(*modules)
        modules.each { |mod| Syntax.enable_should(mod) }
      end

      def syntax=(*values)
        syntaxes = values.flatten
        syntaxes.include?(:expect) ? Syntax.enable_expect : Syntax.disable_expect
        syntaxes.include?(:should) ? Syntax.enable_should : Syntax.disable_should
      end

      def syntax
        [(:should if Syntax.should_enabled?), (:expect if Syntax.expect_enabled?)].compact
      end

      def reset_syntaxes_to_default
        self.syntax = %i[should expect]
        Syntax.warn_about_should!
      end

      # rspec-core decides when it is loaded; `color=` is for standalone use.
      def color?
        ::RSpec.respond_to?(:configuration) ? ::RSpec.configuration.color_enabled? : @color
      end

      def patch_marshal_to_support_partial_doubles=(value)
        value ? MarshalExtension.patch! : MarshalExtension.unpatch!
      end
    end

    def self.configuration = @configuration ||= Configuration.new

    configuration.reset_syntaxes_to_default
  end
end
