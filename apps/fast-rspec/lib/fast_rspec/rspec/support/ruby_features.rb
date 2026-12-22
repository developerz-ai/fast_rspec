# frozen_string_literal: true

require 'rbconfig'
require 'fast_rspec/rspec/support/comparable_version'

module RSpec
  module Support
    module OS
      module_function

      def windows? = RbConfig::CONFIG['host_os'].match?(/cygwin|mswin|mingw|bccwin|wince|emx/)

      def windows_file_path? = ::File::ALT_SEPARATOR == '\\'
    end

    module Ruby
      module_function

      def jruby? = RUBY_PLATFORM == 'java'

      def jruby_version = @jruby_version ||= ComparableVersion.new(JRUBY_VERSION)

      def jruby_9000? = jruby? && JRUBY_VERSION >= '9.0.0.0'

      def rbx? = engine == 'rbx'

      def truffleruby? = engine == 'truffleruby'

      def mri? = engine.nil? || engine == 'ruby'

      def non_mri? = !mri?

      def engine = defined?(RUBY_ENGINE) ? RUBY_ENGINE : nil
      private_class_method :engine
    end

    # Extensions ask these before using newer syntax. Our floor is Ruby 3.2, so most answers
    # are settled.
    module RubyFeatures
      module_function

      def fork_supported? = Process.respond_to?(:fork)
      def optional_and_splat_args_supported? = true
      def caller_locations_supported? = true
      def supports_exception_cause? = true
      def supports_syntax_suggest? = true
      def kw_arg_separation? = true
      def distincts_kw_args_from_positional_hash? = true
      def kw_args_supported? = true
      def required_kw_args_supported? = true
      def supports_rebinding_module_methods? = true
      def module_refinement_supported? = true
      def module_prepends_supported? = true
      def supports_taint? = false

      # TruffleRuby's Ripper is incomplete.
      def ripper_supported? = !Ruby.truffleruby? && !Ruby.rbx?
    end
  end
end
